package core

// Bridge wiring for the real handset model (2026-11-29): the Dart side
// reads Build.MODEL/BRAND through the device channel and passes the
// composed "brand model" string in with initialize; the core stores it
// as hongguoHostModelOverride so the rotation pool pick follows the
// user's actual handset. These tests pin the whole line: sanitize ->
// initialize dispatch -> override -> hint -> pool restriction, plus
// the degrade paths (absent/fake values change nothing).

import (
	"encoding/json"
	"strings"
	"testing"
)

func TestHongguoSanitizeHostModel(t *testing.T) {
	cases := []struct{ raw, want string }{
		{"ALN-AL00", "ALN-AL00"},
		{"HUAWEI ALN-AL00", "HUAWEI ALN-AL00"},
		{"  Redmi   25053RT47C ", "Redmi 25053RT47C"},
		{"", ""},
		{"   ", ""},
		{"unknown", ""},
		{"Unknown", ""},
		{"UNKNOWN DEVICE", ""},
		{"Emulator", ""},
		{"generic_x86_64", ""},
		{"sdk_gphone64_arm64", ""},
		{"Android SDK built for arm64", ""},
		{"Virtual Device", ""},
		{"container-default", ""},
		{"---", ""},
		{strings.Repeat("A", 100), ""},
	}
	for _, tc := range cases {
		if got := hongguoSanitizeHostModel(tc.raw); got != tc.want {
			t.Errorf("hongguoSanitizeHostModel(%q) = %q, want %q", tc.raw, got, tc.want)
		}
	}
}

// initializeHostModelForTest dispatches one initialize request through
// the real JSON entry (the same NativeRequest the FFI bridge calls)
// with the given hostModel (nil = field absent) and requires an ok
// envelope back.
func initializeHostModelForTest(t *testing.T, hostModel *string) {
	t.Helper()
	input := map[string]any{"action": "initialize", "directory": t.TempDir()}
	if hostModel != nil {
		input["hostModel"] = *hostModel
	}
	raw, err := json.Marshal(input)
	if err != nil {
		t.Fatalf("marshal initialize input: %v", err)
	}
	var envelope struct {
		OK bool `json:"ok"`
	}
	if err := json.Unmarshal([]byte(NativeRequest(string(raw))), &envelope); err != nil {
		t.Fatalf("unmarshal initialize response: %v", err)
	}
	if !envelope.OK {
		t.Fatalf("initialize dispatch not ok for hostModel %v", hostModel)
	}
}

func TestHongguoInitializeBridgesHostModel(t *testing.T) {
	// A stub engine keeps the initialize branch out of real engine
	// construction; the model hand-off runs before that check anyway.
	nativeState.Lock()
	oldEngine := nativeState.engine
	nativeState.engine = &nativeEngine{directory: t.TempDir()}
	nativeState.Unlock()
	defer func() {
		nativeState.Lock()
		nativeState.engine = oldEngine
		nativeState.Unlock()
	}()
	oldOverride := hongguoHostModelOverride
	hongguoHostModelOverride = ""
	defer func() { hongguoHostModelOverride = oldOverride }()

	// Exact pool model via the bridge: hint lands, pool collapses to
	// the one matching profile.
	huawei := "HUAWEI ALN-AL00"
	initializeHostModelForTest(t, &huawei)
	if hongguoHostModelOverride != huawei {
		t.Fatalf("override = %q, want %q", hongguoHostModelOverride, huawei)
	}
	if hint := hongguoHostModelHint(); hint != huawei {
		t.Fatalf("hint = %q, want %q", hint, huawei)
	}
	if pool := hongguoPoolForHint(hongguoHostModelHint()); len(pool) != 1 || pool[0].Model != "ALN-AL00" {
		t.Fatalf("pool for bridged exact model = %v, want only ALN-AL00", pool)
	}

	// Brand known but model not in the pool: pool restricted to the
	// same brand family.
	honor := "HONOR Magic6"
	initializeHostModelForTest(t, &honor)
	if pool := hongguoPoolForHint(hongguoHostModelHint()); len(pool) != 1 || pool[0].Brand != "HONOR" {
		t.Fatalf("pool for bridged brand-only model = %v, want only HONOR", pool)
	}

	// A fake value (container default) must not clobber the good one.
	fake := "unknown"
	initializeHostModelForTest(t, &fake)
	if hongguoHostModelOverride != honor {
		t.Fatalf("override after fake initialize = %q, want %q", hongguoHostModelOverride, honor)
	}

	// An initialize without the field (older bridge / background path)
	// must not clobber it either.
	initializeHostModelForTest(t, nil)
	if hongguoHostModelOverride != honor {
		t.Fatalf("override after fieldless initialize = %q, want %q", hongguoHostModelOverride, honor)
	}
}

func TestHongguoSetHostModelNoSignalKeepsWholePool(t *testing.T) {
	oldOverride := hongguoHostModelOverride
	hongguoHostModelOverride = ""
	defer func() { hongguoHostModelOverride = oldOverride }()

	for _, raw := range []string{"", "  ", "unknown", "Emulator", "generic"} {
		hongguoSetHostModel(raw)
		if hongguoHostModelOverride != "" {
			t.Fatalf("hongguoSetHostModel(%q) set override to %q, want it left empty", raw, hongguoHostModelOverride)
		}
	}
	// No signal -> the hint the pool sees is empty -> whole-pool pick,
	// exactly the pre-bridge behaviour.
	if pool := hongguoPoolForHint(hongguoSanitizeHostModel("")); len(pool) != len(hongguoProfilePool) {
		t.Fatalf("pool without model signal = %d profiles, want whole pool %d", len(pool), len(hongguoProfilePool))
	}
}
