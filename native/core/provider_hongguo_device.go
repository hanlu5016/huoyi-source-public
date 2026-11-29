package core

import (
	"bytes"
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"net/http"
	"time"
)

const (
	hongguoDeviceRegisterURL = "https://log.snssdk.com/service/2/device_register/"
	hongguoDeviceRotations   = 3
	// 注册失败退避：首败暂停 30 秒，连续失败翻倍，封顶 10 分钟；成功即清零。
	// 一次注册失败不再让 App 链全死 10 分钟（原 flat 暂停的教训）。
	hongguoDeviceRegisterPauseBase = 30 * time.Second
	hongguoDeviceRegisterPauseMax  = 10 * time.Minute
)

// hongguoDeviceRegisterPauseDuration：第 failures 次连续注册失败后的暂停时长。
func hongguoDeviceRegisterPauseDuration(failures int) time.Duration {
	if failures < 1 {
		failures = 1
	}
	pause := hongguoDeviceRegisterPauseBase
	for i := 1; i < failures; i++ {
		pause *= 2
		if pause >= hongguoDeviceRegisterPauseMax {
			return hongguoDeviceRegisterPauseMax
		}
	}
	return pause
}

func (downloader *Downloader) ensureHongguoDevice(ctx context.Context, rejected string) error {
	client := downloader.hongguoClient()
	client.deviceMu.Lock()
	defer client.deviceMu.Unlock()
	client.mu.Lock()
	current, registered := client.state.DeviceID, client.state.Registered
	client.mu.Unlock()
	// 身份轮换的统一入口（provider_hongguo_identity_rotate.go）：已注册且
	// 本人没被拒时，先校验轮次戳——跨天或换网络即把当前设备当作被拒走
	// 换新注册；旧 state 无戳则收养进当前轮（补戳、不换设备）。同一天
	// 同一网络内戳不变，身份稳定不动。
	if rejected == "" && registered {
		if stale, needsAdopt := downloader.hongguoIdentityStale(); needsAdopt {
			downloader.hongguoAdoptIdentityRound()
		} else if stale {
			rejected = current
		}
	}
	if rejected == "" && registered || rejected != "" && rejected != current {
		return nil
	}
	if time.Now().Before(client.registerPausedUntil) {
		return errors.New("红果设备注册暂不可用")
	}
	// 换新注册（被拒/跨轮/首注）统一走当前轮次：cdid 与机型档案都由轮次
	// 确定性派生——被拒时轮内代数 +1（cdid 随之换新，不再是终身关联键），
	// 跨天/换网络时代数归零、整套按新轮次派生。
	round := downloader.hongguoPrepareIdentityRound(rejected != "")
	deviceID, installID, err := downloader.registerHongguoDevice(ctx)
	if err != nil {
		if ctx.Err() == nil {
			client.registerPauseFailures++
			client.registerPausedUntil = time.Now().Add(hongguoDeviceRegisterPauseDuration(client.registerPauseFailures))
		}
		return err
	}
	client.registerPauseFailures = 0
	client.mu.Lock()
	client.state.DeviceID, client.state.InstallID, client.state.Registered = deviceID, installID, true
	client.state.IdentityDate, client.state.IdentityNet = round.Date, round.Net
	client.state.IdentityGen = round.Gen
	client.state.IdentityProfile = round.Profile.Key
	client.deviceLimited = false
	client.mu.Unlock()
	return nil
}

// hongguoPrepareIdentityRound: fixes the round the upcoming registration
// belongs to and pre-commits the round's cdid/profile (the registration
// itself reads them from state). A rejected device bumps the generation
// inside the same day/network; a first registration or a day/network
// change starts from the current round as derived.
func (downloader *Downloader) hongguoPrepareIdentityRound(rejected bool) hongguoIdentityRound {
	client := downloader.hongguoClient()
	client.mu.Lock()
	stampedDate, stampedNet, stampedGen := client.state.IdentityDate, client.state.IdentityNet, client.state.IdentityGen
	client.mu.Unlock()
	round := downloader.hongguoCurrentRound()
	if rejected && stampedDate == round.Date && stampedNet == round.Net {
		round = hongguoDeriveRound(round.Seed, round.Date, round.Net, stampedGen+1, hongguoHostModelHint())
	}
	client.mu.Lock()
	client.state.CDID = hongguoRoundUUID(round, "cdid")
	client.state.IdentityProfile = round.Profile.Key
	client.mu.Unlock()
	return round
}

func truncateHongguoDeviceID(id string) string {
	if len(id) > 10 {
		return id[:6] + "…" + id[len(id)-4:]
	}
	if len(id) > 4 {
		return "…" + id[len(id)-4:]
	}
	if id == "" {
		return ""
	}
	return "****"
}

func (downloader *Downloader) hongguoDeviceStatus() map[string]any {
	client := downloader.hongguoClient()
	client.mu.Lock()
	defer client.mu.Unlock()
	return map[string]any{
		"registered": client.state.Registered,
		"limited":    client.deviceLimited,
		"hasDevice":  client.state.DeviceID != "",
		"deviceId":   truncateHongguoDeviceID(client.state.DeviceID),
		"installId":  truncateHongguoDeviceID(client.state.InstallID),
	}
}

func (downloader *Downloader) reregisterHongguoDevice(ctx context.Context) error {
	current := downloader.hongguoDeviceID()
	if current == "" {
		return downloader.ensureHongguoDevice(ctx, "")
	}
	return downloader.ensureHongguoDevice(ctx, current)
}

func (downloader *Downloader) hongguoDeviceLimited() bool {
	client := downloader.hongguoClient()
	client.mu.Lock()
	defer client.mu.Unlock()
	return client.deviceLimited
}

func (downloader *Downloader) markHongguoDeviceLimited() {
	client := downloader.hongguoClient()
	client.mu.Lock()
	defer client.mu.Unlock()
	client.deviceLimited = true
}

func (downloader *Downloader) clearHongguoDeviceLimited() {
	client := downloader.hongguoClient()
	client.mu.Lock()
	defer client.mu.Unlock()
	client.deviceLimited = false
}

func (downloader *Downloader) refreshHongguoDevice(ctx context.Context) (bool, error) {
	client := downloader.hongguoClient()
	client.mu.Lock()
	current, registered, limited := client.state.DeviceID, client.state.Registered, client.deviceLimited
	client.mu.Unlock()
	if !registered {
		if err := downloader.ensureHongguoDevice(ctx, ""); err != nil {
			return false, err
		}
		return true, nil
	}
	if !limited {
		return false, nil
	}
	if err := downloader.ensureHongguoDevice(ctx, current); err != nil {
		return false, err
	}
	return true, nil
}

func (downloader *Downloader) hongguoDeviceID() string {
	client := downloader.hongguoClient()
	client.mu.Lock()
	defer client.mu.Unlock()
	return client.state.DeviceID
}

func (downloader *Downloader) registerHongguoDevice(ctx context.Context) (string, string, error) {
	// 注册档案与本轮取流档案同源（hongguoCurrentProfile）：本轮注册时claim
	// 哪台机型，本轮所有匿名线请求就claim哪台，不自相矛盾。
	profile := downloader.hongguoCurrentProfile()
	header := map[string]any{
		"display_name": "红果免费短剧", "aid": 8662, "app_version": "7.4.3.32", "version_code": 74332,
		"manifest_version_code": 74332, "update_version_code": 74332, "channel": profile.Channel, "package": "com.phoenix.read",
		"app_language": "zh", "os": "Android", "os_version": profile.OSVersion, "os_api": profile.OSAPI, "device_model": profile.Model,
		"device_brand": profile.Brand, "device_manufacturer": profile.Manufacturer, "cpu_abi": "arm64-v8a", "density_dpi": profile.DPI,
		"display_density": profile.Density, "resolution": profile.Resolution, "language": "zh", "timezone": 8, "access": "wifi",
		"openudid": randomHex(8), "clientudid": uuidLike(), "cdid": downloader.hongguoCDID(),
		"region": "CN", "tz_name": "Asia/Shanghai", "tz_offset": 28800, "sim_region": "cn", "device_platform": "android",
		"not_request_sender": 0, "is_system_app": 0, "sdk_flavor": "china",
	}
	if profile.Rom != "" {
		header["rom"] = profile.Rom
		header["rom_version"] = profile.Build
	}
	body, err := json.Marshal(map[string]any{"magic_tag": "ss_app_log", "header": header, "_gen_time": time.Now().UnixMilli()})
	if err != nil {
		return "", "", err
	}
	query := hongguoAppQueryProfile("", "", profile)
	query.Set("cdid", downloader.hongguoCDID())
	query.Del("device_id")
	query.Del("iid")
	query.Set("req_id", uuidLike())
	request, err := http.NewRequestWithContext(ctx, http.MethodPost, hongguoDeviceRegisterURL, bytes.NewReader(body))
	if err != nil {
		return "", "", err
	}
	request.Header.Set("User-Agent", hongguoAppUserAgentFor(profile))
	request.Header.Set("Accept", "application/json")
	request.Header.Set("Content-Type", "application/json; charset=utf-8")
	placeholder := downloader.hongguoDeviceID()
	response, err := downloader.doPreparedCatalogRequest(request, 20*time.Second, func(prepared *http.Request) {
		// 注册请求也带播放器签名头，用注册前本地占位设备号签；请求体形状不动。
		hongguoPrepareSignedRequest(prepared, query, body, time.Now(), true, placeholder)
	})
	if err != nil {
		return "", "", err
	}
	client := downloader.hongguoClient()
	client.mu.Lock()
	client.hongguoStoreCookies(request.URL.Host, response)
	client.mu.Unlock()
	content, err := io.ReadAll(io.LimitReader(response.Body, 64<<10))
	response.Body.Close()
	if err != nil {
		return "", "", err
	}
	if response.StatusCode != http.StatusOK {
		return "", "", fmt.Errorf("红果设备注册 HTTP %d", response.StatusCode)
	}
	var result map[string]any
	decoder := json.NewDecoder(bytes.NewReader(content))
	decoder.UseNumber()
	if err := decoder.Decode(&result); err != nil {
		return "", "", errors.New("红果设备注册返回格式异常")
	}
	deviceID, installID := mapString(result, "device_id_str", "device_id"), mapString(result, "install_id_str", "install_id")
	if !hongguoNumericID.MatchString(deviceID) || !hongguoNumericID.MatchString(installID) || deviceID == "0" || installID == "0" {
		return "", "", errors.New("红果设备注册未返回设备号")
	}
	return deviceID, installID, nil
}
