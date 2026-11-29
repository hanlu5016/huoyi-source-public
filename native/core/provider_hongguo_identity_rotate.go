package core

// Anonymous-line identity rotation: one identity round per (day, network).
//
// Policy (user order 2026-11-29): the anonymous playback identity must not
// be a lifelong set. A round is keyed by (install seed, local date, network
// stamp, generation):
//
//   - date changes (crossed midnight)  -> new round, generation resets to 0
//   - network stamp changes (Wi-Fi <-> mobile data, another Wi-Fi)
//     -> new round, generation resets to 0
//   - server rejects the device (existing ensureHongguoDevice rejected path)
//     -> generation +1 inside the same day/network, re-register at once
//   - same day, same network, no rejection -> the identity is stable and is
//     reproduced bit-for-bit: the locally generated parts (cdid, openudid,
//     clientudid, profile pick) are derived deterministically from the round
//     key instead of being rolled fresh on every registration.
//
// Rotation only ever happens inside ensureHongguoDevice / hongguoAnonCurrent,
// which run before a catalog/detail/resolve call — never while a resolved
// stream is playing (playback consumes URLs, not the identity), so a round
// change cannot cut a stream mid-episode.
//
// The account (logged-in) line is untouched: it keeps its own session device
// and the legacy profile rendering below.

import (
	"crypto/sha256"
	"encoding/hex"
	"fmt"
	"net"
	"os"
	"sort"
	"strconv"
	"strings"
	"sync"
	"time"
	"unicode"
)

// hongguoDeviceProfile: one internally consistent handset profile. Every
// field the anonymous line claims (registration header, app query, UA) is
// rendered from the single current profile so a round never contradicts
// itself.
type hongguoDeviceProfile struct {
	Key          string // pool key (the model string)
	Brand        string
	Manufacturer string
	Model        string
	Build        string // Build/<Build> in the UA; also rom_version when set
	Rom          string // registration "rom" (Xiaomi family only)
	OSVersion    string
	OSAPI        int
	Resolution   string // header form "2772x1280"
	DPI          int
	Density      string
	Channel      string
	Cronet       string // TTNetVersion tag inside the app UA
}

// hongguoProfilePool: same-tier mainstream handsets. The first entry is the
// legacy pooled profile (Redmi 25053RT47C) and the second is the legacy
// anonymous-registration profile (Xiaomi 23127PN0CC), so pre-rotation
// behaviour is a subset of the pool.
var hongguoProfilePool = []hongguoDeviceProfile{
	{Key: "25053RT47C", Brand: "Redmi", Manufacturer: "Xiaomi", Model: "25053RT47C", Build: "BP2A.250605.031.A3", Rom: "OS2.0", OSVersion: "16", OSAPI: 36, Resolution: "2772x1280", DPI: 520, Density: "xxhdpi", Channel: "update_64", Cronet: "04657795 2026-01-23 QuicVersion:c67e9834 2025-09-08"},
	{Key: "23127PN0CC", Brand: "Xiaomi", Manufacturer: "Xiaomi", Model: "23127PN0CC", Build: "UKQ1.230804.001", OSVersion: "14", OSAPI: 34, Resolution: "2670x1200", DPI: 460, Density: "xxxhdpi", Channel: "xiaomi_8662_64", Cronet: "8d40f833 2026-03-03 QuicVersion:21ac1950 2025-11-18"},
	{Key: "PGT-AN10", Brand: "HONOR", Manufacturer: "HONOR", Model: "PGT-AN10", Build: "V417IR", OSVersion: "12", OSAPI: 31, Resolution: "2848x1312", DPI: 480, Density: "xxhdpi", Channel: "update_64", Cronet: "04657795 2026-01-23 QuicVersion:c67e9834 2025-09-08"},
	{Key: "ALN-AL00", Brand: "HUAWEI", Manufacturer: "HUAWEI", Model: "ALN-AL00", Build: "ALN-AL00 4.0.0.132", OSVersion: "12", OSAPI: 31, Resolution: "2720x1260", DPI: 480, Density: "xxhdpi", Channel: "update_64", Cronet: "04657795 2026-01-23 QuicVersion:c67e9834 2025-09-08"},
	{Key: "V2324A", Brand: "vivo", Manufacturer: "vivo", Model: "V2324A", Build: "UP1A.231005.007", OSVersion: "14", OSAPI: 34, Resolution: "2800x1260", DPI: 480, Density: "xxhdpi", Channel: "update_64", Cronet: "8d40f833 2026-03-03 QuicVersion:21ac1950 2025-11-18"},
	{Key: "SM-S9180", Brand: "samsung", Manufacturer: "samsung", Model: "SM-S9180", Build: "UP1A.231005.007", OSVersion: "14", OSAPI: 34, Resolution: "3088x1440", DPI: 600, Density: "xxxhdpi", Channel: "update_64", Cronet: "8d40f833 2026-03-03 QuicVersion:21ac1950 2025-11-18"},
}

// hongguoLegacyProfile: the profile every pre-rotation build claimed. The
// account line and any not-yet-rotated state keep rendering exactly this.
func hongguoLegacyProfile() hongguoDeviceProfile { return hongguoProfilePool[0] }

func hongguoProfileByKey(key string) (hongguoDeviceProfile, bool) {
	for _, profile := range hongguoProfilePool {
		if profile.Key == key {
			return profile, true
		}
	}
	return hongguoDeviceProfile{}, false
}

// hongguoBrandFamily: brand keyword groups used to keep the pool pick in
// the user's own handset family when the real model is known.
func hongguoBrandFamily(text string) string {
	lower := strings.ToLower(text)
	switch {
	case strings.Contains(lower, "huawei") || strings.Contains(lower, "华为"):
		return "huawei"
	case strings.Contains(lower, "honor") || strings.Contains(lower, "荣耀"):
		return "honor"
	case strings.Contains(lower, "xiaomi") || strings.Contains(lower, "redmi") || strings.Contains(lower, "小米") || strings.Contains(lower, "红米"):
		return "xiaomi"
	case strings.Contains(lower, "vivo"):
		return "vivo"
	case strings.Contains(lower, "samsung") || strings.Contains(lower, "三星"):
		return "samsung"
	case strings.Contains(lower, "oppo") || strings.Contains(lower, "oneplus"):
		return "oppo"
	}
	return ""
}

func hongguoProfileFamily(profile hongguoDeviceProfile) string {
	if family := hongguoBrandFamily(profile.Brand); family != "" {
		return family
	}
	return hongguoBrandFamily(profile.Manufacturer)
}

// hongguoPoolForHint: restrict the pool by the real handset when known —
// an exact pool model wins outright, otherwise only same-family profiles
// are candidates, otherwise the whole pool.
func hongguoPoolForHint(hint string) []hongguoDeviceProfile {
	hint = strings.TrimSpace(hint)
	if hint == "" {
		return hongguoProfilePool
	}
	for _, profile := range hongguoProfilePool {
		if strings.EqualFold(profile.Model, hint) {
			return []hongguoDeviceProfile{profile}
		}
	}
	family := hongguoBrandFamily(hint)
	if family == "" {
		return hongguoProfilePool
	}
	var same []hongguoDeviceProfile
	for _, profile := range hongguoProfilePool {
		if hongguoProfileFamily(profile) == family {
			same = append(same, profile)
		}
	}
	if len(same) == 0 {
		return hongguoProfilePool
	}
	return same
}

// --- real handset hint -------------------------------------------------

// hongguoHostModelOverride: explicit real-model input — the Dart bridge
// passes the handset model in with initialize (see hongguoSetHostModel),
// tests set it directly. Empty = fall back to the build.prop probe.
var hongguoHostModelOverride string

var hongguoBuildPropPaths = []string{"/system/build.prop", "/vendor/build.prop", "/odm/build.prop", "/product/build.prop"}

var (
	hongguoHostModelOnce  sync.Once
	hongguoHostModelCache string
)

// hongguoHostModelHint: the real handset model as far as the core can
// know it. First choice is the bridge-supplied value (Dart reads
// Build.MODEL/BRAND via the device channel and passes them in with
// initialize); the build.prop probe below is the in-core fallback for
// hosts where the bridge supplied nothing. Both empty -> "" and the
// pool pick simply spans the whole pool.
func hongguoHostModelHint() string {
	if hongguoHostModelOverride != "" {
		return hongguoHostModelOverride
	}
	hongguoHostModelOnce.Do(func() {
		hongguoHostModelCache = hongguoProbeBuildPropModel()
	})
	return hongguoHostModelCache
}

// hongguoFakeModelMarkers: substrings that mark a model string as a
// container/emulator default rather than a real handset model. The
// HarmonyOS container the app ships in may rewrite Build fields to a
// container default, so a bridged value hitting any marker is treated
// as "no signal" — the same fake set the Dart side filters with
// (AppDevice.fakeHostModelTokens); keep the two lists in sync.
var hongguoFakeModelMarkers = []string{
	"unknown", "emulator", "generic", "sdk", "virtual", "container",
	"genymotion", "goldfish", "ranchu", "vbox", "容器",
}

// hongguoSanitizeHostModel: normalize a bridge-supplied model string
// (collapse whitespace, cap length) and reject empty/obviously fake
// values. "" means "no usable signal".
func hongguoSanitizeHostModel(raw string) string {
	model := strings.Join(strings.Fields(raw), " ")
	if model == "" || len(model) > 96 {
		return ""
	}
	hasAlnum := false
	for _, r := range model {
		if unicode.IsLetter(r) || unicode.IsDigit(r) {
			hasAlnum = true
			break
		}
	}
	if !hasAlnum {
		return ""
	}
	lower := strings.ToLower(model)
	for _, marker := range hongguoFakeModelMarkers {
		if strings.Contains(lower, marker) {
			return ""
		}
	}
	return model
}

// hongguoSetHostModel: the initialize-time entry for the bridge-supplied
// handset model. A value that sanitizes to "" is ignored rather than
// stored: initialize can be dispatched more than once (background
// downloads first, UI later), and a later call that failed to read the
// model must not wipe a good value an earlier call delivered. On a
// fresh process the override starts "", so "never supplied" still
// degrades to the build.prop probe / whole-pool pick exactly as before.
func hongguoSetHostModel(raw string) {
	if model := hongguoSanitizeHostModel(raw); model != "" {
		hongguoHostModelOverride = model
	}
}

func hongguoProbeBuildPropModel() string {
	model, brand := "", ""
	for _, path := range hongguoBuildPropPaths {
		content, err := os.ReadFile(path)
		if err != nil {
			continue
		}
		for _, line := range strings.Split(string(content), "\n") {
			key, value, ok := strings.Cut(line, "=")
			if !ok {
				continue
			}
			switch strings.TrimSpace(key) {
			case "ro.product.model", "ro.product.system.model":
				if model == "" {
					model = strings.TrimSpace(value)
				}
			case "ro.product.brand", "ro.product.system.brand":
				if brand == "" {
					brand = strings.TrimSpace(value)
				}
			}
		}
		if model != "" {
			break
		}
	}
	if brand != "" && model != "" && !strings.Contains(strings.ToLower(model), strings.ToLower(brand)) {
		return brand + " " + model
	}
	return model
}

// --- round stamps ------------------------------------------------------

// hongguoTodayFunc / hongguoNetworkStampFunc are seams for tests.
var hongguoTodayFunc = func() string { return time.Now().Format("2006-01-02") }

var hongguoNetworkStampFunc = hongguoNetworkStamp

// hongguoNetworkStamp: a short hash of the device's current non-loopback
// IPv4 addresses. Switching Wi-Fi <-> mobile data or joining another
// network changes the local addresses, which is the in-core signal for
// "the IP changed"; the public egress IP is not knowable in-core without
// phoning a third-party echo service, which this deliberately avoids.
func hongguoNetworkStamp() string {
	interfaces, err := net.Interfaces()
	if err != nil {
		return "netunknown"
	}
	var addresses []string
	for _, iface := range interfaces {
		if iface.Flags&net.FlagLoopback != 0 || iface.Flags&net.FlagUp == 0 {
			continue
		}
		addrs, err := iface.Addrs()
		if err != nil {
			continue
		}
		for _, addr := range addrs {
			var ip net.IP
			switch typed := addr.(type) {
			case *net.IPNet:
				ip = typed.IP
			case *net.IPAddr:
				ip = typed.IP
			}
			if ip == nil || ip.IsLoopback() {
				continue
			}
			if v4 := ip.To4(); v4 != nil {
				addresses = append(addresses, v4.String())
			}
		}
	}
	if len(addresses) == 0 {
		return "netoffline"
	}
	sort.Strings(addresses)
	sum := sha256.Sum256([]byte(strings.Join(addresses, ",")))
	return hex.EncodeToString(sum[:])[:16]
}

// --- deterministic round derivation ------------------------------------

type hongguoIdentityRound struct {
	Seed    string
	Date    string
	Net     string
	Gen     int
	Profile hongguoDeviceProfile
}

func hongguoRoundDigest(round hongguoIdentityRound, purpose string) []byte {
	sum := sha256.Sum256([]byte(strings.Join([]string{
		"hongguo-round-v1", round.Seed, round.Date, round.Net,
		strconv.Itoa(round.Gen), purpose,
	}, "|")))
	return sum[:]
}

// hongguoDeriveRound: pure derivation — the same (seed, date, net, gen)
// always yields the same profile and the same locally generated ids.
func hongguoDeriveRound(seed, date, netStamp string, gen int, hint string) hongguoIdentityRound {
	round := hongguoIdentityRound{Seed: seed, Date: date, Net: netStamp, Gen: gen}
	pool := hongguoPoolForHint(hint)
	digest := hongguoRoundDigest(round, "profile")
	index := int(digest[0])<<8 | int(digest[1])
	round.Profile = pool[index%len(pool)]
	return round
}

// hongguoRoundUUID: a uuid-shaped id derived from the round key.
func hongguoRoundUUID(round hongguoIdentityRound, purpose string) string {
	raw := hex.EncodeToString(hongguoRoundDigest(round, purpose))[:32]
	return raw[:8] + "-" + raw[8:12] + "-" + raw[12:16] + "-" + raw[16:20] + "-" + raw[20:]
}

func hongguoRoundHex(round hongguoIdentityRound, purpose string, bytes int) string {
	return hex.EncodeToString(hongguoRoundDigest(round, purpose))[:bytes*2]
}

// hongguoCurrentRound: the round the persisted state should be on now.
// Reads (and on first use creates) the persistent install seed.
func (downloader *Downloader) hongguoCurrentRound() hongguoIdentityRound {
	client := downloader.hongguoClient()
	client.mu.Lock()
	seed, gen := client.state.IdentitySeed, client.state.IdentityGen
	if seed == "" {
		seed = uuidLike()
		client.state.IdentitySeed = seed
	}
	date, netStamp := client.state.IdentityDate, client.state.IdentityNet
	client.mu.Unlock()
	today, currentNet := hongguoTodayFunc(), hongguoNetworkStampFunc()
	if date != today || netStamp != currentNet {
		gen = 0 // a new day or a new network starts a fresh generation chain
	}
	return hongguoDeriveRound(seed, today, currentNet, gen, hongguoHostModelHint())
}

// hongguoStampedRound: the round the persisted stamps describe (today's
// round when nothing is stamped yet). The anonymous registration derives
// from this — not from the wall-clock round — so the ids it registers and
// the stamps it is validated against always describe the same round.
func (downloader *Downloader) hongguoStampedRound() hongguoIdentityRound {
	client := downloader.hongguoClient()
	client.mu.Lock()
	seed, date, netStamp, gen := client.state.IdentitySeed, client.state.IdentityDate, client.state.IdentityNet, client.state.IdentityGen
	if seed == "" {
		seed = uuidLike()
		client.state.IdentitySeed = seed
	}
	client.mu.Unlock()
	if date == "" {
		date, netStamp, gen = hongguoTodayFunc(), hongguoNetworkStampFunc(), 0
	}
	return hongguoDeriveRound(seed, date, netStamp, gen, hongguoHostModelHint())
}

// hongguoIdentityStale reports whether the persisted identity belongs to
// an older round: (stale, needsAdopt). needsAdopt is the upgrade path — a
// state written before rotation existed has no stamps; it is adopted into
// the current round as-is instead of forcing a re-registration.
func (downloader *Downloader) hongguoIdentityStale() (stale, needsAdopt bool) {
	client := downloader.hongguoClient()
	client.mu.Lock()
	date, netStamp := client.state.IdentityDate, client.state.IdentityNet
	client.mu.Unlock()
	if date == "" && netStamp == "" {
		return false, true
	}
	return date != hongguoTodayFunc() || netStamp != hongguoNetworkStampFunc(), false
}

// hongguoAdoptIdentityRound: stamp a pre-rotation state into the current
// round without touching its device.
func (downloader *Downloader) hongguoAdoptIdentityRound() {
	round := downloader.hongguoCurrentRound()
	client := downloader.hongguoClient()
	client.mu.Lock()
	defer client.mu.Unlock()
	client.state.IdentityDate = round.Date
	client.state.IdentityNet = round.Net
	if _, ok := hongguoProfileByKey(client.state.IdentityProfile); !ok {
		client.state.IdentityProfile = hongguoLegacyProfile().Key
	}
}

// hongguoCurrentProfile: the profile the anonymous line currently claims —
// the persisted round profile once a rotation has stamped one, the legacy
// profile before that (and on the account line, always).
func (downloader *Downloader) hongguoCurrentProfile() hongguoDeviceProfile {
	client := downloader.hongguoClient()
	client.mu.Lock()
	key := client.state.IdentityProfile
	client.mu.Unlock()
	if profile, ok := hongguoProfileByKey(key); ok {
		return profile
	}
	return hongguoLegacyProfile()
}

// --- profile rendering ---------------------------------------------------

// hongguoAppUserAgentFor renders the app UA for a profile (74332 line).
func hongguoAppUserAgentFor(profile hongguoDeviceProfile) string {
	return fmt.Sprintf("com.phoenix.read/74332 (Linux; U; Android %s; zh_CN; %s; Build/%s; Cronet/TTNetVersion:%s)",
		profile.OSVersion, profile.Model, profile.Build, profile.Cronet)
}

// hongguoQueryResolution: query form of a profile resolution ("1280*2772").
func hongguoQueryResolution(profile hongguoDeviceProfile) string {
	parts := strings.SplitN(profile.Resolution, "x", 2)
	if len(parts) != 2 {
		return profile.Resolution
	}
	return parts[1] + "*" + parts[0]
}
