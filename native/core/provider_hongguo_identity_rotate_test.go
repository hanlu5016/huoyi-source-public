package core

// Identity rotation (provider_hongguo_identity_rotate.go): one anonymous
// identity round per (day, network), generation bumps on rejection, and
// full stability inside a round.

import (
	"context"
	"encoding/json"
	"net/http"
	"reflect"
	"strconv"
	"strings"
	"testing"
)

// hongguoPinRoundStamps swaps the date/network seams for the duration of
// a test.
func hongguoPinRoundStamps(t *testing.T, today, netStamp string) {
	t.Helper()
	oldToday, oldNet := hongguoTodayFunc, hongguoNetworkStampFunc
	hongguoTodayFunc = func() string { return today }
	hongguoNetworkStampFunc = func() string { return netStamp }
	t.Cleanup(func() { hongguoTodayFunc, hongguoNetworkStampFunc = oldToday, oldNet })
}

// hongguoRotateFixture: a downloader whose transport counts device
// registrations and hands out sequential device ids.
func hongguoRotateFixture(t *testing.T) (*Downloader, *int) {
	t.Helper()
	registers := 0
	d := sourceFixtureDownloader(t, func(request *http.Request) (*http.Response, error) {
		if strings.Contains(request.URL.Path, "device_register") {
			registers++
			id := strconv.Itoa(2000 + registers)
			return sourceFixtureResponse(request, http.StatusOK, `{"device_id_str":"`+id+`","install_id_str":"`+id+`9"}`), nil
		}
		return sourceFixtureResponse(request, http.StatusOK, `{"code":0,"data":{}}`), nil
	})
	d.cfg.Retries = 1
	return d, &registers
}

func hongguoSeedState(d *Downloader, date, netStamp string, gen int) {
	client := d.hongguoClient()
	client.mu.Lock()
	defer client.mu.Unlock()
	client.state.DeviceID, client.state.InstallID, client.state.Registered = "7", "8", true
	client.state.CDID = "original-cdid"
	client.state.IdentitySeed = "seed-fixed"
	client.state.IdentityDate, client.state.IdentityNet, client.state.IdentityGen = date, netStamp, gen
}

func TestHongguoRoundDerivationDeterministic(t *testing.T) {
	a := hongguoDeriveRound("seed", "2026-11-29", "netA", 0, "")
	b := hongguoDeriveRound("seed", "2026-11-29", "netA", 0, "")
	if a.Profile != b.Profile || hongguoRoundUUID(a, "cdid") != hongguoRoundUUID(b, "cdid") {
		t.Fatal("same round key must reproduce the same profile and cdid")
	}
	if hongguoRoundUUID(a, "cdid") == hongguoRoundUUID(a, "anon-cdid") {
		t.Fatal("different purposes must derive different ids")
	}
	nextDay := hongguoDeriveRound("seed", "2026-11-30", "netA", 0, "")
	if hongguoRoundUUID(nextDay, "cdid") == hongguoRoundUUID(a, "cdid") {
		t.Fatal("a new day must derive a new cdid")
	}
	otherNet := hongguoDeriveRound("seed", "2026-11-29", "netB", 0, "")
	if hongguoRoundUUID(otherNet, "cdid") == hongguoRoundUUID(a, "cdid") {
		t.Fatal("a new network must derive a new cdid")
	}
	rejected := hongguoDeriveRound("seed", "2026-11-29", "netA", 1, "")
	if hongguoRoundUUID(rejected, "cdid") == hongguoRoundUUID(a, "cdid") {
		t.Fatal("a generation bump must derive a new cdid")
	}
	otherSeed := hongguoDeriveRound("seed-2", "2026-11-29", "netA", 0, "")
	if hongguoRoundUUID(otherSeed, "cdid") == hongguoRoundUUID(a, "cdid") {
		t.Fatal("a different install seed must derive a different cdid")
	}
}

func TestHongguoPoolForHintBrandMatching(t *testing.T) {
	if pool := hongguoPoolForHint("23127PN0CC"); len(pool) != 1 || pool[0].Model != "23127PN0CC" {
		t.Fatal("an exact pool model must win outright", pool)
	}
	if pool := hongguoPoolForHint("HUAWEI SGT-AL10"); len(pool) != 1 || pool[0].Brand != "HUAWEI" {
		t.Fatal("a Huawei handset must restrict the pool to the Huawei family", pool)
	}
	if pool := hongguoPoolForHint("HONOR Magic6"); len(pool) != 1 || pool[0].Brand != "HONOR" {
		t.Fatal("an Honor handset must restrict the pool to the Honor family", pool)
	}
	if pool := hongguoPoolForHint("Xiaomi 14"); len(pool) != 2 {
		t.Fatal("a Xiaomi handset must see both Xiaomi-family profiles", pool)
	}
	if pool := hongguoPoolForHint(""); len(pool) != len(hongguoProfilePool) {
		t.Fatal("no hint must span the whole pool")
	}
	if pool := hongguoPoolForHint("UnknownBrand X1"); len(pool) != len(hongguoProfilePool) {
		t.Fatal("an unknown brand must fall back to the whole pool")
	}
	// The derived profile for a Huawei hint must be the Huawei profile on
	// every day/network, never a Samsung one.
	for _, date := range []string{"2026-11-29", "2026-11-30", "2026-12-01"} {
		for _, netStamp := range []string{"netA", "netB"} {
			round := hongguoDeriveRound("seed", date, netStamp, 0, "HUAWEI SGT-AL10")
			if round.Profile.Brand != "HUAWEI" {
				t.Fatalf("Huawei hint derived %s on %s/%s", round.Profile.Brand, date, netStamp)
			}
		}
	}
}

func TestHongguoProfileRenderingLegacyParity(t *testing.T) {
	if got := hongguoAppUserAgentFor(hongguoLegacyProfile()); got != hongguoAppUserAgent {
		t.Fatalf("legacy profile UA drifted:\n%s\n%s", got, hongguoAppUserAgent)
	}
	xiaomi, ok := hongguoProfileByKey("23127PN0CC")
	if !ok {
		t.Fatal("anon legacy profile missing from pool")
	}
	if got := hongguoAppUserAgentFor(xiaomi); got != hongguoAnonUserAgent {
		t.Fatalf("anon legacy profile UA drifted:\n%s\n%s", got, hongguoAnonUserAgent)
	}
	if got, want := hongguoAppQueryProfile("7", "8", hongguoLegacyProfile()), hongguoAppQuery("7", "8"); !reflect.DeepEqual(got, want) {
		t.Fatalf("legacy profile query drifted:\n%v\n%v", got, want)
	}
	for _, profile := range hongguoProfilePool {
		ua := hongguoAppUserAgentFor(profile)
		if !strings.Contains(ua, "/74332 ") || !strings.Contains(ua, profile.Model) || !strings.Contains(ua, "Android "+profile.OSVersion) {
			t.Fatal("profile UA must carry the 74332 line, its model and its OS", profile.Key, ua)
		}
	}
}

func TestHongguoIdentitySameDaySameNetworkStable(t *testing.T) {
	hongguoPinRoundStamps(t, "2026-11-29", "netA")
	d, registers := hongguoRotateFixture(t)
	hongguoSeedState(d, "2026-11-29", "netA", 0)
	if err := d.ensureHongguoDevice(context.Background(), ""); err != nil {
		t.Fatal(err)
	}
	if *registers != 0 {
		t.Fatal("same day, same network must not re-register", *registers)
	}
	if state := d.hongguoCatalogSnapshot(); state.DeviceID != "7" || state.CDID != "original-cdid" {
		t.Fatal("identity must stay untouched inside a round", state)
	}
}

func TestHongguoIdentityAdoptsPreRotationState(t *testing.T) {
	hongguoPinRoundStamps(t, "2026-11-29", "netA")
	d, registers := hongguoRotateFixture(t)
	client := d.hongguoClient()
	client.mu.Lock()
	client.state.DeviceID, client.state.InstallID, client.state.Registered = "7", "8", true
	client.state.CDID = "original-cdid"
	client.mu.Unlock()
	if err := d.ensureHongguoDevice(context.Background(), ""); err != nil {
		t.Fatal(err)
	}
	if *registers != 0 {
		t.Fatal("adopting a pre-rotation state must not re-register", *registers)
	}
	state := d.hongguoCatalogSnapshot()
	if state.DeviceID != "7" || state.CDID != "original-cdid" {
		t.Fatal("adoption must keep the existing device", state)
	}
	if state.IdentityDate != "2026-11-29" || state.IdentityNet != "netA" || state.IdentitySeed == "" {
		t.Fatal("adoption must stamp the current round", state)
	}
	// The next ensure is now inside the round: still no registration.
	if err := d.ensureHongguoDevice(context.Background(), ""); err != nil {
		t.Fatal(err)
	}
	if *registers != 0 {
		t.Fatal("adopted state must be stable", *registers)
	}
}

func TestHongguoIdentityRotatesAcrossDay(t *testing.T) {
	hongguoPinRoundStamps(t, "2026-11-29", "netA")
	d, registers := hongguoRotateFixture(t)
	hongguoSeedState(d, "2026-11-28", "netA", 3)
	if err := d.ensureHongguoDevice(context.Background(), ""); err != nil {
		t.Fatal(err)
	}
	if *registers != 1 {
		t.Fatal("crossing a day must re-register exactly once", *registers)
	}
	state := d.hongguoCatalogSnapshot()
	if state.DeviceID != "2001" {
		t.Fatal("rotation must install the newly registered device", state)
	}
	if state.IdentityDate != "2026-11-29" || state.IdentityNet != "netA" || state.IdentityGen != 0 {
		t.Fatal("a new day must restamp the round with generation 0", state)
	}
	want := hongguoDeriveRound("seed-fixed", "2026-11-29", "netA", 0, hongguoHostModelHint())
	if state.CDID != hongguoRoundUUID(want, "cdid") || state.CDID == "original-cdid" {
		t.Fatal("rotation must install the round-derived cdid", state.CDID)
	}
	if state.IdentityProfile != want.Profile.Key {
		t.Fatal("rotation must stamp the round profile", state)
	}
	// Stable again inside the new round.
	if err := d.ensureHongguoDevice(context.Background(), ""); err != nil {
		t.Fatal(err)
	}
	if *registers != 1 {
		t.Fatal("the new round must be stable", *registers)
	}
}

func TestHongguoIdentityRotatesOnNetworkChange(t *testing.T) {
	hongguoPinRoundStamps(t, "2026-11-29", "netB")
	d, registers := hongguoRotateFixture(t)
	hongguoSeedState(d, "2026-11-29", "netA", 0)
	if err := d.ensureHongguoDevice(context.Background(), ""); err != nil {
		t.Fatal(err)
	}
	if *registers != 1 {
		t.Fatal("a network change must re-register exactly once", *registers)
	}
	if state := d.hongguoCatalogSnapshot(); state.IdentityNet != "netB" || state.IdentityGen != 0 {
		t.Fatal("a network change must restamp with generation 0", state)
	}
}

func TestHongguoIdentityRejectionBumpsGeneration(t *testing.T) {
	hongguoPinRoundStamps(t, "2026-11-29", "netA")
	d, registers := hongguoRotateFixture(t)
	hongguoSeedState(d, "2026-11-29", "netA", 0)
	gen0 := hongguoDeriveRound("seed-fixed", "2026-11-29", "netA", 0, hongguoHostModelHint())
	gen1 := hongguoDeriveRound("seed-fixed", "2026-11-29", "netA", 1, hongguoHostModelHint())
	if err := d.ensureHongguoDevice(context.Background(), "7"); err != nil {
		t.Fatal(err)
	}
	if *registers != 1 {
		t.Fatal("a rejection must re-register exactly once", *registers)
	}
	state := d.hongguoCatalogSnapshot()
	if state.IdentityGen != 1 || state.IdentityDate != "2026-11-29" || state.IdentityNet != "netA" {
		t.Fatal("a rejection must bump the generation inside the same round", state)
	}
	if state.CDID != hongguoRoundUUID(gen1, "cdid") || state.CDID == hongguoRoundUUID(gen0, "cdid") {
		t.Fatal("a rejection must move the cdid to the next generation", state.CDID)
	}
}

func TestHongguoIdentityStampsSurviveRestore(t *testing.T) {
	d, _ := hongguoRotateFixture(t)
	original := &hongguoCatalogState{
		Version: 1, DeviceID: "7", InstallID: "8", CDID: "cdid-x", Registered: true,
		Feeds:           map[string]hongguoCatalogCursor{},
		IdentitySeed:    "seed-fixed", IdentityDate: "2026-11-29", IdentityNet: "netA",
		IdentityGen: 2, IdentityProfile: "V2324A",
	}
	raw, err := json.Marshal(original)
	if err != nil {
		t.Fatal(err)
	}
	var decoded hongguoCatalogState
	if err := json.Unmarshal(raw, &decoded); err != nil {
		t.Fatal(err)
	}
	if decoded.IdentitySeed != original.IdentitySeed || decoded.IdentityDate != original.IdentityDate ||
		decoded.IdentityNet != original.IdentityNet || decoded.IdentityGen != original.IdentityGen ||
		decoded.IdentityProfile != original.IdentityProfile || decoded.CDID != original.CDID {
		t.Fatal("identity stamps must round-trip through the persisted state", decoded)
	}
	d.restoreHongguoCatalog(&decoded)
	state := d.hongguoCatalogSnapshot()
	if state.IdentityDate != "2026-11-29" || state.IdentityGen != 2 || state.IdentityProfile != "V2324A" {
		t.Fatal("restore must keep the identity stamps", state)
	}
	if profile := d.hongguoCurrentProfile(); profile.Key != "V2324A" {
		t.Fatal("the restored round profile must drive rendering", profile)
	}
}

func TestHongguoReadsDoNotRotate(t *testing.T) {
	hongguoPinRoundStamps(t, "2026-11-29", "netA")
	d, registers := hongguoRotateFixture(t)
	hongguoSeedState(d, "2026-11-28", "netA", 0) // stale round on purpose
	before := d.hongguoCatalogSnapshot()
	// The fetch/ladder read paths (snapshot, CDID) must stay pure reads:
	// rotation is reserved for ensure boundaries so nothing mid-resolution
	// (and nothing already playing) can be cut by a round change.
	_ = d.hongguoCatalogSnapshot()
	_ = d.hongguoCDID()
	_ = d.hongguoCurrentProfile()
	after := d.hongguoCatalogSnapshot()
	if *registers != 0 || !reflect.DeepEqual(before, after) {
		t.Fatal("read paths must not rotate the identity", *registers, after)
	}
}

func TestHongguoAnonIdentityFollowsRound(t *testing.T) {
	hongguoPinRoundStamps(t, "2026-11-29", "netA")
	registers := 0
	d := sourceFixtureDownloader(t, func(request *http.Request) (*http.Response, error) {
		if strings.Contains(request.URL.Path, "device_register") {
			registers++
			id := strconv.Itoa(3000 + registers)
			return sourceFixtureResponse(request, http.StatusOK, `{"device_id_str":"`+id+`","install_id_str":"`+id+`9"}`), nil
		}
		return sourceFixtureResponse(request, http.StatusOK, `{}`), nil
	})
	client := d.hongguoClient()
	client.mu.Lock()
	client.state.IdentitySeed = "seed-fixed"
	client.state.IdentityDate, client.state.IdentityNet, client.state.IdentityGen = "2026-11-29", "netA", 0
	client.mu.Unlock()

	first, err := d.hongguoAnonCurrent(context.Background())
	if err != nil {
		t.Fatal(err)
	}
	round0 := hongguoDeriveRound("seed-fixed", "2026-11-29", "netA", 0, hongguoHostModelHint())
	if first.CDID != hongguoRoundUUID(round0, "anon-cdid") {
		t.Fatal("anon registration must derive its cdid from the round", first.CDID)
	}
	again, err := d.hongguoAnonCurrent(context.Background())
	if err != nil {
		t.Fatal(err)
	}
	if again != first || registers != 1 {
		t.Fatal("inside a round the anon identity must be cached", registers, again)
	}
	// TTL expiry inside the same round re-registers deterministically:
	// the same round reproduces the same anonymous identity.
	state := d.hongguoAnonState()
	state.mu.Lock()
	state.expiresAt = state.expiresAt.Add(-2 * hongguoAnonIdentityTTL)
	state.mu.Unlock()
	renewed, err := d.hongguoAnonCurrent(context.Background())
	if err != nil {
		t.Fatal(err)
	}
	if registers != 2 || renewed.CDID != first.CDID {
		t.Fatal("re-registering inside a round must reproduce the same identity", registers, renewed.CDID, first.CDID)
	}
	// A generation bump on the pooled line (server rejection) moves the
	// anonymous identity to the new generation too.
	client.mu.Lock()
	client.state.IdentityGen = 1
	client.mu.Unlock()
	moved, err := d.hongguoAnonCurrent(context.Background())
	if err != nil {
		t.Fatal(err)
	}
	round1 := hongguoDeriveRound("seed-fixed", "2026-11-29", "netA", 1, hongguoHostModelHint())
	if registers != 3 || moved.CDID != hongguoRoundUUID(round1, "anon-cdid") || moved.CDID == first.CDID {
		t.Fatal("a generation bump must re-register the anon identity in the new generation", registers, moved.CDID)
	}
}
