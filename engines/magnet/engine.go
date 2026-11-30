package main

// P2P 磁力直连引擎（魔蚁第一步，2026-11-28 落树）。
//
// 形态：c-shared .so，由壳侧 :magnet 独立进程的 Kotlin 服务
// System.load 后经 JNI 垫片调用 EngineStart/EngineStop；引擎在
// 进程内起一个只绑 127.0.0.1 的回环 HTTP 服务，主进程（壳）与
// 播放器只经回环 HTTP 与它说话（控制口 + 流口，令牌校验）。
//
// 协议（全部 JSON，请求头 X-Engine-Token 或 ?token= 带令牌）：
//   GET  /health          → {"ok":true,"version":"1.0.0","tasks":N}
//   POST /add             {"magnet":"...","peers":["ip:port"]}
//                         → {"task":"<infohash 十六进制>"}
//                           peers 只供本机联调/诊断，壳不传。
//   GET  /status?task=id  → {"task","state","peers","speedBps",
//                            "downloaded","total","fileName","fileSize"}
//                           state: parsing|buffering|ready|failed
//   GET  /play/<taskid>   → 文件流（Range，ServeContent 应答）
//   POST /stop            {"task":"id"} → 停任务（已下分片留盘）
//
// 选文件口径与 115/网盘侧一致：多文件种子取最大文件。
// 起播门槛（SPIKE 第四节条件 4 的引擎侧判定）：首段连续分片
// ≥4MB 或 ≥文件头 2%，且尾分片到手 → state=ready。
//
// 许可证：anacrolix/torrent v1.63.0（MPL-2.0），全传递依赖审计
// 见 SPIKE.md（GPL/AGPL 零）；引擎包内附 LICENSES.txt。

/*
#include <stdlib.h>
*/
import "C"

import (
	"crypto/rand"
	"crypto/subtle"
	"encoding/hex"
	"encoding/json"
	"net"
	"net/http"
	"strings"
	"sync"
	"time"
	"unsafe"

	"github.com/anacrolix/torrent"
	"golang.org/x/time/rate"
)

const engineVersion = "1.0.0"

// 起播门槛：首段连续字节下限（与 SPIKE 第四节条件 4 一致）。
const headGateBytes = 4 << 20

var defaultTrackers = []string{
	"udp://tracker.opentrackr.org:1337/announce",
	"udp://open.tracker.cl:1337/announce",
	"udp://tracker.openbittorrent.com:6969/announce",
	"udp://exodus.desync.com:6969/announce",
	"http://tracker.openbittorrent.com:80/announce",
}

type startConfig struct {
	DataDir   string `json:"dataDir"`
	Token     string `json:"token"`
	UploadKBs int    `json:"uploadKBs"`
}

type engine struct {
	cl      *torrent.Client
	srv     *http.Server
	ln      net.Listener
	token   string
	dataDir string
	mu      sync.Mutex
	tasks   map[string]*engTask
}

type engTask struct {
	id      string
	tor     *torrent.Torrent
	addedAt time.Time

	mu           sync.Mutex
	file         *torrent.File
	lastSampleAt time.Time
	lastBytes    int64
	speedBps     int64
}

var (
	engMu sync.Mutex
	eng   *engine
)

//export EnginePing
func EnginePing() *C.char { return C.CString("pong") }

//export EngineStart
func EngineStart(configJson *C.char) *C.char {
	out, _ := json.Marshal(startEngine(C.GoString(configJson)))
	return C.CString(string(out))
}

//export EngineStop
func EngineStop() {
	engMu.Lock()
	e := eng
	eng = nil
	engMu.Unlock()
	if e == nil {
		return
	}
	e.shutdown()
}

//export EngineFree
func EngineFree(s *C.char) { C.free(unsafe.Pointer(s)) }

func startEngine(raw string) map[string]any {
	engMu.Lock()
	defer engMu.Unlock()
	if eng != nil {
		return map[string]any{
			"ok": true, "port": eng.ln.Addr().(*net.TCPAddr).Port,
			"token": eng.token, "version": engineVersion,
		}
	}
	var cfg startConfig
	if err := json.Unmarshal([]byte(raw), &cfg); err != nil {
		return map[string]any{"ok": false, "error": "config json invalid"}
	}
	if strings.TrimSpace(cfg.DataDir) == "" {
		return map[string]any{"ok": false, "error": "dataDir empty"}
	}
	token := strings.TrimSpace(cfg.Token)
	if token == "" {
		buf := make([]byte, 16)
		if _, err := rand.Read(buf); err != nil {
			return map[string]any{"ok": false, "error": "token gen failed"}
		}
		token = hex.EncodeToString(buf)
	}
	ccfg := torrent.NewDefaultClientConfig()
	ccfg.DataDir = cfg.DataDir
	ccfg.ListenPort = 0
	ccfg.Seed = true
	uploadKBs := cfg.UploadKBs
	if uploadKBs <= 0 {
		uploadKBs = 512
	}
	ccfg.UploadRateLimiter = rate.NewLimiter(
		rate.Limit(uploadKBs*1024), uploadKBs*1024)
	cl, err := torrent.NewClient(ccfg)
	if err != nil {
		return map[string]any{"ok": false, "error": "client: " + err.Error()}
	}
	e := &engine{cl: cl, token: token, dataDir: cfg.DataDir, tasks: map[string]*engTask{}}
	mux := http.NewServeMux()
	mux.HandleFunc("/health", e.handleHealth)
	mux.HandleFunc("/add", e.handleAdd)
	mux.HandleFunc("/status", e.handleStatus)
	mux.HandleFunc("/play/", e.handlePlay)
	mux.HandleFunc("/stop", e.handleStop)
	ln, err := net.Listen("tcp", "127.0.0.1:0")
	if err != nil {
		cl.Close()
		return map[string]any{"ok": false, "error": "listen: " + err.Error()}
	}
	e.ln = ln
	e.srv = &http.Server{Handler: e.auth(mux)}
	go func() { _ = e.srv.Serve(ln) }()
	eng = e
	return map[string]any{
		"ok": true, "port": ln.Addr().(*net.TCPAddr).Port,
		"token": token, "version": engineVersion,
	}
}

func (e *engine) shutdown() {
	if e.srv != nil {
		_ = e.srv.Close()
	}
	e.mu.Lock()
	tasks := make([]*engTask, 0, len(e.tasks))
	for _, t := range e.tasks {
		tasks = append(tasks, t)
	}
	e.tasks = map[string]*engTask{}
	e.mu.Unlock()
	// 先停任务再关客户端（尖刺实测的关停时序，避免存储关库警告）。
	for _, t := range tasks {
		t.tor.Drop()
	}
	e.cl.Close()
}

func (e *engine) auth(next http.Handler) http.Handler {
	return http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		got := r.Header.Get("X-Engine-Token")
		if got == "" {
			got = r.URL.Query().Get("token")
		}
		if subtle.ConstantTimeCompare([]byte(got), []byte(e.token)) != 1 {
			http.Error(w, "unauthorized", http.StatusUnauthorized)
			return
		}
		next.ServeHTTP(w, r)
	})
}

func writeJson(w http.ResponseWriter, code int, v any) {
	w.Header().Set("Content-Type", "application/json")
	w.WriteHeader(code)
	_ = json.NewEncoder(w).Encode(v)
}

func (e *engine) handleHealth(w http.ResponseWriter, r *http.Request) {
	e.mu.Lock()
	n := len(e.tasks)
	e.mu.Unlock()
	writeJson(w, http.StatusOK, map[string]any{
		"ok": true, "version": engineVersion, "tasks": n,
	})
}

func (e *engine) handleAdd(w http.ResponseWriter, r *http.Request) {
	if r.Method != http.MethodPost {
		http.Error(w, "method", http.StatusMethodNotAllowed)
		return
	}
	var body struct {
		Magnet string   `json:"magnet"`
		Peers  []string `json:"peers"`
	}
	if err := json.NewDecoder(r.Body).Decode(&body); err != nil ||
		strings.TrimSpace(body.Magnet) == "" {
		writeJson(w, http.StatusBadRequest, map[string]any{
			"ok": false, "error": "magnet required"})
		return
	}
	spec, err := torrent.TorrentSpecFromMagnetUri(body.Magnet)
	if err != nil {
		writeJson(w, http.StatusBadRequest, map[string]any{
			"ok": false, "error": "magnet invalid"})
		return
	}
	id := spec.InfoHash.HexString()
	e.mu.Lock()
	if t, ok := e.tasks[id]; ok {
		e.mu.Unlock()
		writeJson(w, http.StatusOK, map[string]any{"ok": true, "task": t.id})
		return
	}
	e.mu.Unlock()
	spec.Trackers = append(spec.Trackers, defaultTrackers)
	if len(body.Peers) > 0 {
		spec.PeerAddrs = append(spec.PeerAddrs, body.Peers...)
	}
	tor, _, err := e.cl.AddTorrentSpec(spec)
	if err != nil {
		writeJson(w, http.StatusInternalServerError, map[string]any{
			"ok": false, "error": "add failed"})
		return
	}
	t := &engTask{id: id, tor: tor, addedAt: time.Now()}
	e.mu.Lock()
	e.tasks[id] = t
	e.mu.Unlock()
	go t.watchInfo()
	writeJson(w, http.StatusOK, map[string]any{"ok": true, "task": id})
}

// 元数据到手后选最大文件，并把头/尾分片提为最高优先。
func (t *engTask) watchInfo() {
	<-t.tor.GotInfo()
	files := t.tor.Files()
	var best *torrent.File
	for _, f := range files {
		if best == nil || f.Length() > best.Length() {
			best = f
		}
	}
	if best == nil {
		return
	}
	t.mu.Lock()
	t.file = best
	t.mu.Unlock()
	info := t.tor.Info()
	if info == nil {
		return
	}
	pieceLen := info.PieceLength
	headPieces := int((headGateBytes + pieceLen - 1) / pieceLen)
	begin := best.BeginPieceIndex()
	end := best.EndPieceIndex()
	for i := begin; i < end && i < begin+headPieces; i++ {
		t.tor.Piece(i).SetPriority(torrent.PiecePriorityNow)
	}
	if end > begin {
		t.tor.Piece(end - 1).SetPriority(torrent.PiecePriorityNow)
	}
	best.Download()
}

func (t *engTask) snapshot() map[string]any {
	out := map[string]any{"task": t.id}
	stats := t.tor.Stats()
	out["peers"] = stats.ActivePeers
	// 速度采样：相邻两次 status 之间的字节差。
	now := time.Now()
	bytesRead := stats.BytesRead.Int64()
	t.mu.Lock()
	if !t.lastSampleAt.IsZero() {
		dt := now.Sub(t.lastSampleAt).Seconds()
		if dt > 0.2 {
			t.speedBps = int64(float64(bytesRead-t.lastBytes) / dt)
			t.lastBytes = bytesRead
			t.lastSampleAt = now
		}
	} else {
		t.lastBytes = bytesRead
		t.lastSampleAt = now
	}
	speed := t.speedBps
	file := t.file
	t.mu.Unlock()
	out["speedBps"] = speed
	if t.tor.Info() == nil || file == nil {
		out["state"] = "parsing"
		out["downloaded"] = 0
		out["total"] = 0
		out["fileName"] = ""
		out["fileSize"] = 0
		return out
	}
	out["fileName"] = file.DisplayPath()
	out["fileSize"] = file.Length()
	out["downloaded"] = file.BytesCompleted()
	out["total"] = file.Length()
	if headReady(t.tor, file) {
		out["state"] = "ready"
	} else {
		out["state"] = "buffering"
	}
	return out
}

// 起播门槛：首段连续分片 ≥4MB 或 ≥文件长度 2%，且尾分片到手。
func headReady(tor *torrent.Torrent, f *torrent.File) bool {
	info := tor.Info()
	if info == nil {
		return false
	}
	pieceLen := info.PieceLength
	begin := f.BeginPieceIndex()
	end := f.EndPieceIndex()
	if end <= begin {
		return false
	}
	runs := tor.PieceStateRuns()
	idx := 0
	contig := 0
	tailComplete := false
	for _, run := range runs {
		next := idx + run.Length
		if idx <= end-1 && end-1 < next {
			tailComplete = run.Complete
		}
		lo := idx
		if lo < begin {
			lo = begin
		}
		hi := next
		if hi > end {
			hi = end
		}
		// 只统计从 begin 起无间断的完整分片：游程与文件区间的
		// 交叠起点必须正好接在已统计的连续段之后。
		if hi > lo && lo == begin+contig && run.Complete {
			contig += hi - lo
		}
		idx = next
		if idx >= end {
			break
		}
	}
	headBytes := int64(contig)*pieceLen - (f.Offset() - int64(begin)*pieceLen)
	if headBytes < 0 {
		headBytes = 0
	}
	if headBytes > f.Length() {
		headBytes = f.Length()
	}
	headOK := headBytes >= headGateBytes || headBytes*100 >= f.Length()*2
	return headOK && tailComplete
}

func (e *engine) lookup(id string) *engTask {
	e.mu.Lock()
	defer e.mu.Unlock()
	return e.tasks[id]
}

func (e *engine) handleStatus(w http.ResponseWriter, r *http.Request) {
	t := e.lookup(r.URL.Query().Get("task"))
	if t == nil {
		writeJson(w, http.StatusNotFound, map[string]any{
			"ok": false, "error": "task not found"})
		return
	}
	out := t.snapshot()
	out["ok"] = true
	writeJson(w, http.StatusOK, out)
}

func (e *engine) handlePlay(w http.ResponseWriter, r *http.Request) {
	id := strings.TrimPrefix(r.URL.Path, "/play/")
	t := e.lookup(id)
	if t == nil {
		http.NotFound(w, r)
		return
	}
	t.mu.Lock()
	file := t.file
	t.mu.Unlock()
	if file == nil {
		http.Error(w, "metadata not ready", http.StatusConflict)
		return
	}
	rd := file.NewReader()
	defer rd.Close()
	rd.SetReadahead(headGateBytes)
	http.ServeContent(w, r, file.DisplayPath(), t.addedAt, rd)
}

func (e *engine) handleStop(w http.ResponseWriter, r *http.Request) {
	if r.Method != http.MethodPost {
		http.Error(w, "method", http.StatusMethodNotAllowed)
		return
	}
	var body struct {
		Task string `json:"task"`
	}
	if err := json.NewDecoder(r.Body).Decode(&body); err != nil {
		writeJson(w, http.StatusBadRequest, map[string]any{
			"ok": false, "error": "task required"})
		return
	}
	e.mu.Lock()
	t := e.tasks[body.Task]
	delete(e.tasks, body.Task)
	e.mu.Unlock()
	if t == nil {
		writeJson(w, http.StatusNotFound, map[string]any{
			"ok": false, "error": "task not found"})
		return
	}
	t.tor.Drop()
	writeJson(w, http.StatusOK, map[string]any{"ok": true})
}
