package runtime

import (
	"context"
	"errors"
	"fmt"
	"math"
	"math/rand"
	"slices"
	"strings"
	"sync"
	"time"

	"github.com/google/uuid"

	"github.com/koan0717/ios-game-server-app/backend/internal/models"
)

type mockServerState struct {
	running          bool
	containerID      string
	logs             []models.ConsoleLogEntry
	players          []models.OnlinePlayer
	whitelistEnabled bool
	whitelist        []string
	ops              map[string]bool
	startedAt        time.Time
	tickCount        int
	timeOfDay        string
}

// MockRuntime simulates game server containers realistically with boot logs,
// oscillating metrics, player rosters, an interactive command interpreter,
// and real tar.gz backups stored under DATA_DIR/backups.
type MockRuntime struct {
	dataDir string

	mu     sync.Mutex
	states map[string]*mockServerState
	subs   map[string]map[chan models.ConsoleLogEntry]struct{}
	onStop func(serverID string)
	onConf func(serverID string, whitelistEnabled bool, whitelist []string)
}

// NewMockRuntime creates a new MockRuntime storing archives in dataDir.
func NewMockRuntime(dataDir string) *MockRuntime {
	return &MockRuntime{
		dataDir: dataDir,
		states:  make(map[string]*mockServerState),
		subs:    make(map[string]map[chan models.ConsoleLogEntry]struct{}),
	}
}

func (m *MockRuntime) Mode() string { return models.RuntimeMock }

// SetCallbacks installs optional hooks invoked when mock commands stop a server or alter whitelist.
func (m *MockRuntime) SetCallbacks(onStop func(serverID string), onWhitelist func(serverID string, enabled bool, list []string)) {
	m.mu.Lock()
	defer m.mu.Unlock()
	m.onStop = onStop
	m.onConf = onWhitelist
}

// SetPlayers replaces the active simulated player list (useful for tests).
func (m *MockRuntime) SetPlayers(serverID string, players []models.OnlinePlayer) {
	m.mu.Lock()
	defer m.mu.Unlock()
	st := m.ensureStateLocked(serverID)
	cp := make([]models.OnlinePlayer, len(players))
	copy(cp, players)
	st.players = cp
}

// SyncConfig mirrors whitelist config changes into the mock runtime state.
func (m *MockRuntime) SyncConfig(srv *models.GameServer) {
	m.mu.Lock()
	defer m.mu.Unlock()
	st := m.ensureStateLocked(srv.ID)
	st.whitelistEnabled = srv.Config.WhitelistEnabled
	st.whitelist = slices.Clone(srv.Config.Whitelist)
}

func (m *MockRuntime) ensureStateLocked(serverID string) *mockServerState {
	st, ok := m.states[serverID]
	if !ok {
		st = &mockServerState{
			logs:      []models.ConsoleLogEntry{},
			players:   []models.OnlinePlayer{},
			whitelist: []string{},
			ops:       make(map[string]bool),
			timeOfDay: "day",
		}
		m.states[serverID] = st
	}
	return st
}

func (m *MockRuntime) Start(_ context.Context, srv *models.GameServer) (string, error) {
	srvDir, err := serverDataDir(m.dataDir, srv.ID)
	if err == nil {
		_ = ensureServerSeedFiles(srvDir, srv)
	}

	m.mu.Lock()
	st := m.ensureStateLocked(srv.ID)
	if st.containerID == "" {
		st.containerID = "mock-" + uuid.NewString()[:12]
	}
	st.running = true
	st.startedAt = time.Now().UTC()
	st.tickCount = 0
	st.whitelistEnabled = srv.Config.WhitelistEnabled
	st.whitelist = slices.Clone(srv.Config.Whitelist)
	st.players = starterPlayersForTemplate(srv.TemplateID, st.ops)
	cid := st.containerID
	bootLines := bootLogsForTemplate(srv)
	m.mu.Unlock()

	for _, line := range bootLines {
		m.appendLog(srv.ID, line.level, line.msg)
	}
	return cid, nil
}

func (m *MockRuntime) Stop(_ context.Context, srv *models.GameServer) error {
	m.mu.Lock()
	st := m.ensureStateLocked(srv.ID)
	st.running = false
	st.players = []models.OnlinePlayer{}
	m.mu.Unlock()

	m.appendLog(srv.ID, models.LogSystem, fmt.Sprintf("Stopping %s...", srv.Name))
	m.appendLog(srv.ID, models.LogInfo, "Saving worlds and flushing buffers...")
	m.appendLog(srv.ID, models.LogSystem, "Server stopped cleanly.")
	return nil
}

func (m *MockRuntime) Restart(ctx context.Context, srv *models.GameServer) error {
	if err := m.Stop(ctx, srv); err != nil {
		return err
	}
	_, err := m.Start(ctx, srv)
	return err
}

func (m *MockRuntime) Remove(_ context.Context, srv *models.GameServer) error {
	m.mu.Lock()
	delete(m.states, srv.ID)
	m.mu.Unlock()
	removeServerDiskData(m.dataDir, srv.ID)
	return nil
}

func (m *MockRuntime) SendCommand(_ context.Context, srv *models.GameServer, command string) (string, error) {
	raw := strings.TrimSpace(command)
	if raw == "" {
		return "", errors.New("command cannot be empty")
	}
	m.appendLog(srv.ID, models.LogCmd, "> "+raw)

	fields := strings.Fields(raw)
	cmd := strings.ToLower(fields[0])
	args := fields[1:]

	m.mu.Lock()
	st := m.ensureStateLocked(srv.ID)
	if !st.running {
		m.mu.Unlock()
		return "", errors.New("server is not running")
	}

	var output string
	var notifyStop bool
	var notifyWhitelist bool
	var wlEnabled bool
	var wlCopy []string

	switch cmd {
	case "help":
		output = "Available commands: help, list, say <msg>, op <player>, deop <player>, kick <player>, whitelist <add|remove|list|on|off>, save-all, time set <val>, stop"
	case "list":
		names := make([]string, 0, len(st.players))
		for _, p := range st.players {
			names = append(names, p.Name)
		}
		if len(names) == 0 {
			output = fmt.Sprintf("There are 0 of a max of %d players online.", srv.MaxPlayers)
		} else {
			output = fmt.Sprintf("There are %d of a max of %d players online: %s", len(names), srv.MaxPlayers, strings.Join(names, ", "))
		}
	case "say":
		msg := strings.TrimSpace(strings.TrimPrefix(raw, fields[0]))
		if msg == "" {
			output = "Usage: say <message>"
		} else {
			output = "[Server] " + msg
		}
	case "op":
		if len(args) < 1 {
			output = "Usage: op <player>"
		} else {
			name := args[0]
			st.ops[strings.ToLower(name)] = true
			for i := range st.players {
				if strings.EqualFold(st.players[i].Name, name) {
					st.players[i].IsOp = true
				}
			}
			output = fmt.Sprintf("Made %s a server operator", name)
		}
	case "deop":
		if len(args) < 1 {
			output = "Usage: deop <player>"
		} else {
			name := args[0]
			delete(st.ops, strings.ToLower(name))
			for i := range st.players {
				if strings.EqualFold(st.players[i].Name, name) {
					st.players[i].IsOp = false
				}
			}
			output = fmt.Sprintf("Made %s no longer a server operator", name)
		}
	case "kick":
		if len(args) < 1 {
			output = "Usage: kick <player>"
		} else {
			name := args[0]
			idx := -1
			for i, p := range st.players {
				if strings.EqualFold(p.Name, name) {
					idx = i
					break
				}
			}
			if idx == -1 {
				output = fmt.Sprintf("Player %s not found", name)
			} else {
				removed := st.players[idx].Name
				st.players = append(st.players[:idx], st.players[idx+1:]...)
				output = fmt.Sprintf("Kicked %s from the game", removed)
			}
		}
	case "whitelist":
		if len(args) < 1 {
			output = "Usage: whitelist <add|remove|list|on|off>"
		} else {
			sub := strings.ToLower(args[0])
			switch sub {
			case "on":
				st.whitelistEnabled = true
				output = "Whitelist is now turned on"
				notifyWhitelist = true
			case "off":
				st.whitelistEnabled = false
				output = "Whitelist is now turned off"
				notifyWhitelist = true
			case "list":
				if len(st.whitelist) == 0 {
					output = "There are no whitelisted players"
				} else {
					output = fmt.Sprintf("There are %d whitelisted players: %s", len(st.whitelist), strings.Join(st.whitelist, ", "))
				}
			case "add":
				if len(args) < 2 {
					output = "Usage: whitelist add <player>"
				} else {
					name := args[1]
					if containsIgnoreCase(st.whitelist, name) {
						output = fmt.Sprintf("%s is already whitelisted", name)
					} else {
						st.whitelist = append(st.whitelist, name)
						output = fmt.Sprintf("Added %s to the whitelist", name)
						notifyWhitelist = true
					}
				}
			case "remove":
				if len(args) < 2 {
					output = "Usage: whitelist remove <player>"
				} else {
					name := args[1]
					next := make([]string, 0, len(st.whitelist))
					found := false
					for _, w := range st.whitelist {
						if strings.EqualFold(w, name) {
							found = true
							continue
						}
						next = append(next, w)
					}
					if found {
						st.whitelist = next
						output = fmt.Sprintf("Removed %s from the whitelist", name)
						notifyWhitelist = true
					} else {
						output = fmt.Sprintf("%s is not whitelisted", name)
					}
				}
			default:
				output = "Usage: whitelist <add|remove|list|on|off>"
			}
			if notifyWhitelist {
				wlEnabled = st.whitelistEnabled
				wlCopy = slices.Clone(st.whitelist)
			}
		}
	case "save-all":
		output = "Saved the game (all chunks flushed to disk)"
	case "time":
		if len(args) >= 2 && strings.EqualFold(args[0], "set") {
			st.timeOfDay = args[1]
			output = fmt.Sprintf("Set the time to %s", args[1])
		} else {
			output = fmt.Sprintf("Current time is %s", st.timeOfDay)
		}
	case "stop":
		st.running = false
		st.players = []models.OnlinePlayer{}
		output = "Stopping the server"
		notifyStop = true
	default:
		output = fmt.Sprintf("Executed command %q on %s", raw, srv.TemplateID)
	}
	onStop := m.onStop
	onConf := m.onConf
	m.mu.Unlock()

	m.appendLog(srv.ID, models.LogInfo, output)
	if notifyWhitelist && onConf != nil {
		onConf(srv.ID, wlEnabled, wlCopy)
	}
	if notifyStop && onStop != nil {
		onStop(srv.ID)
	}
	return output, nil
}

func (m *MockRuntime) GetMetrics(_ context.Context, srv *models.GameServer) (models.MetricsPoint, error) {
	now := time.Now().UTC()
	m.mu.Lock()
	st := m.ensureStateLocked(srv.ID)
	if !st.running || srv.Status != models.StatusRunning {
		m.mu.Unlock()
		return models.MetricsPoint{
			Timestamp:     now,
			CPUPercent:    0,
			MemoryUsedMb:  0,
			MemoryLimitMb: srv.MemoryLimitMb,
			OnlinePlayers: 0,
			TPS:           0,
		}, nil
	}

	st.tickCount++
	phase := float64(st.tickCount) * 0.45
	playerCount := len(st.players)
	var driftMsg string

	// Occasional simulated player join/leave events after initial warmup ticks.
	if st.tickCount > 10 && st.tickCount%12 == 0 && srv.TemplateID != "custom-docker" {
		pool := []string{"Steve", "Alex", "Yuki", "Kenji", "Mina", "Sora", "Kai"}
		if playerCount > 0 && rand.Intn(2) == 0 {
			left := st.players[playerCount-1].Name
			st.players = st.players[:playerCount-1]
			playerCount--
			driftMsg = fmt.Sprintf("%s left the game", left)
		} else if playerCount < srv.MaxPlayers && playerCount < 4 {
			for _, candidate := range pool {
				if !hasPlayer(st.players, candidate) {
					st.players = append(st.players, models.OnlinePlayer{
						Name:     candidate,
						UUID:     uuid.NewString(),
						JoinedAt: now,
						PingMs:   18 + rand.Intn(45),
						IsOp:     st.ops[strings.ToLower(candidate)],
					})
					playerCount++
					driftMsg = fmt.Sprintf("%s joined the game", candidate)
					break
				}
			}
		}
	}

	baseCPU := 8.0 + float64(playerCount)*4.5
	cpu := clamp(baseCPU+math.Sin(phase)*5.2+(rand.Float64()*2.5-1.25), 1.5, 96.0)

	limit := float64(srv.MemoryLimitMb)
	if limit <= 0 {
		limit = 2048
	}
	memRatio := 0.28 + float64(playerCount)*0.045 + math.Cos(phase*0.7)*0.03
	memUsed := clamp(limit*memRatio, 64, limit*0.95)
	tps := clamp(20.0-math.Max(0, (cpu-60)*0.08)-(rand.Float64()*0.15), 14.0, 20.0)
	m.mu.Unlock()

	if driftMsg != "" {
		m.appendLog(srv.ID, models.LogInfo, driftMsg)
	}

	return models.MetricsPoint{
		Timestamp:     now,
		CPUPercent:    round2(cpu),
		MemoryUsedMb:  round2(memUsed),
		MemoryLimitMb: srv.MemoryLimitMb,
		OnlinePlayers: playerCount,
		TPS:           round2(tps),
	}, nil
}

func (m *MockRuntime) GetPlayers(_ context.Context, srv *models.GameServer) ([]models.OnlinePlayer, error) {
	m.mu.Lock()
	defer m.mu.Unlock()
	st := m.ensureStateLocked(srv.ID)
	out := make([]models.OnlinePlayer, len(st.players))
	copy(out, st.players)
	return out, nil
}

func (m *MockRuntime) GetLogs(_ context.Context, srv *models.GameServer, tail int) ([]models.ConsoleLogEntry, error) {
	if tail <= 0 {
		tail = 100
	}
	m.mu.Lock()
	defer m.mu.Unlock()
	st := m.ensureStateLocked(srv.ID)
	if len(st.logs) == 0 {
		return []models.ConsoleLogEntry{}, nil
	}
	start := 0
	if len(st.logs) > tail {
		start = len(st.logs) - tail
	}
	out := make([]models.ConsoleLogEntry, len(st.logs)-start)
	copy(out, st.logs[start:])
	return out, nil
}

func (m *MockRuntime) SubscribeLogs(serverID string) (<-chan models.ConsoleLogEntry, func()) {
	ch := make(chan models.ConsoleLogEntry, 64)
	m.mu.Lock()
	if m.subs[serverID] == nil {
		m.subs[serverID] = make(map[chan models.ConsoleLogEntry]struct{})
	}
	m.subs[serverID][ch] = struct{}{}
	m.mu.Unlock()

	return ch, func() {
		m.mu.Lock()
		if s := m.subs[serverID]; s != nil {
			delete(s, ch)
			if len(s) == 0 {
				delete(m.subs, serverID)
			}
		}
		m.mu.Unlock()
	}
}

func (m *MockRuntime) CreateBackup(_ context.Context, srv *models.GameServer, label string) (models.BackupRecord, error) {
	rec, err := createTarGzBackup(m.dataDir, srv, label)
	if err != nil {
		return models.BackupRecord{}, err
	}
	m.appendLog(srv.ID, models.LogSystem, fmt.Sprintf("Backup %s created (%d bytes)", rec.ID, rec.SizeBytes))
	return rec, nil
}

func (m *MockRuntime) RestoreBackup(_ context.Context, srv *models.GameServer, backup models.BackupRecord) error {
	if err := restoreTarGzBackup(m.dataDir, srv, backup); err != nil {
		return err
	}
	m.appendLog(srv.ID, models.LogSystem, fmt.Sprintf("Restored backup %s (%s)", backup.ID, backup.Label))
	return nil
}

func (m *MockRuntime) appendLog(serverID, level, msg string) {
	entry := models.ConsoleLogEntry{
		ID:        "log_" + uuid.NewString()[:8],
		Timestamp: time.Now().UTC(),
		Level:     level,
		Message:   msg,
	}
	m.mu.Lock()
	st := m.ensureStateLocked(serverID)
	st.logs = append(st.logs, entry)
	if len(st.logs) > 500 {
		st.logs = st.logs[len(st.logs)-500:]
	}
	subs := make([]chan models.ConsoleLogEntry, 0, len(m.subs[serverID]))
	for ch := range m.subs[serverID] {
		subs = append(subs, ch)
	}
	m.mu.Unlock()

	for _, ch := range subs {
		select {
		case ch <- entry:
		default:
		}
	}
}

type logLine struct {
	level string
	msg   string
}

func bootLogsForTemplate(srv *models.GameServer) []logLine {
	switch srv.TemplateID {
	case "minecraft-java":
		return []logLine{
			{models.LogSystem, fmt.Sprintf("[mock] Starting %s (%s:%s)", srv.Name, srv.DockerImage, srv.DockerTag)},
			{models.LogInfo, "[Server thread/INFO]: Starting minecraft server version 1.21.4"},
			{models.LogInfo, fmt.Sprintf("[Server thread/INFO]: Starting Minecraft server on *:%d", srv.Port)},
			{models.LogInfo, "[Server thread/INFO]: Preparing level \"world\""},
			{models.LogInfo, "[Server thread/INFO]: Done (2.184s)! For help, type \"help\""},
		}
	case "minecraft-bedrock":
		return []logLine{
			{models.LogSystem, fmt.Sprintf("[mock] Starting %s (%s:%s)", srv.Name, srv.DockerImage, srv.DockerTag)},
			{models.LogInfo, "NO LOG FILE! - setting up server logging..."},
			{models.LogInfo, fmt.Sprintf("IPv4 supported, port: %d", srv.Port)},
			{models.LogInfo, "Server started."},
		}
	case "palworld":
		return []logLine{
			{models.LogSystem, fmt.Sprintf("[mock] Starting %s (%s:%s)", srv.Name, srv.DockerImage, srv.DockerTag)},
			{models.LogInfo, "Setting breakpad minidump AppID = 2394010"},
			{models.LogInfo, fmt.Sprintf("Palworld dedicated server listening on UDP %d", srv.Port)},
			{models.LogInfo, "RCON server started on port 25575"},
		}
	case "terraria":
		return []logLine{
			{models.LogSystem, fmt.Sprintf("[mock] Starting %s (%s:%s)", srv.Name, srv.DockerImage, srv.DockerTag)},
			{models.LogInfo, "Terraria Server v1.4.4.9"},
			{models.LogInfo, "Loading world data: 100%"},
			{models.LogInfo, fmt.Sprintf("Listening on port %d. Type 'help' for commands.", srv.Port)},
		}
	case "valheim":
		return []logLine{
			{models.LogSystem, fmt.Sprintf("[mock] Starting %s (%s:%s)", srv.Name, srv.DockerImage, srv.DockerTag)},
			{models.LogInfo, "Game server connected"},
			{models.LogInfo, fmt.Sprintf("Opened Steam/PlayFab socket on UDP %d", srv.Port)},
			{models.LogInfo, "World Midgard ready for Vikings."},
		}
	case "factorio":
		return []logLine{
			{models.LogSystem, fmt.Sprintf("[mock] Starting %s (%s:%s)", srv.Name, srv.DockerImage, srv.DockerTag)},
			{models.LogInfo, "Loading map /factorio/saves/factory.zip"},
			{models.LogInfo, fmt.Sprintf("Hosting game at IP ADDR:({0.0.0.0:%d})", srv.Port)},
			{models.LogInfo, "Changing state from(CreatingGame) to(InGame)"},
		}
	default:
		img := srv.DockerImage
		if img == "" {
			img = "custom-container"
		}
		return []logLine{
			{models.LogSystem, fmt.Sprintf("[mock] Starting custom container %s (%s:%s)", srv.Name, img, srv.DockerTag)},
			{models.LogInfo, fmt.Sprintf("Exposing port %d/%s", srv.Port, srv.Protocol)},
			{models.LogInfo, "Container healthy and ready."},
		}
	}
}

func starterPlayersForTemplate(templateID string, ops map[string]bool) []models.OnlinePlayer {
	now := time.Now().UTC()
	var names []string
	switch templateID {
	case "minecraft-java", "minecraft-bedrock":
		names = []string{"Steve", "Alex"}
	case "palworld", "valheim", "terraria", "factorio":
		names = []string{"Yuki", "Kenji"}
	default:
		return []models.OnlinePlayer{}
	}
	out := make([]models.OnlinePlayer, 0, len(names))
	for i, n := range names {
		out = append(out, models.OnlinePlayer{
			Name:     n,
			UUID:     uuid.NewString(),
			JoinedAt: now.Add(-time.Duration(i*3+1) * time.Minute),
			PingMs:   22 + i*9,
			IsOp:     ops[strings.ToLower(n)],
		})
	}
	return out
}

func hasPlayer(list []models.OnlinePlayer, name string) bool {
	for _, p := range list {
		if strings.EqualFold(p.Name, name) {
			return true
		}
	}
	return false
}

func containsIgnoreCase(list []string, target string) bool {
	for _, s := range list {
		if strings.EqualFold(s, target) {
			return true
		}
	}
	return false
}

func clamp(v, lo, hi float64) float64 {
	if v < lo {
		return lo
	}
	if v > hi {
		return hi
	}
	return v
}

func round2(v float64) float64 {
	return math.Round(v*100) / 100
}
