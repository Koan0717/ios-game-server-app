package runtime

import (
	"context"
	"crypto/rand"
	"errors"
	"fmt"
	"math/big"
	"strings"
	"sync"
	"time"

	"github.com/google/uuid"
	"github.com/gorilla/websocket"

	"github.com/koan0717/ios-game-server-app/backend/internal/models"
)

const roomCodeAlphabet = "ABCDEFGHJKLMNPQRSTUVWXYZ23456789"

type roomClient struct {
	player  models.RoomPlayer
	conn    *websocket.Conn
	writeMu sync.Mutex
}

func (c *roomClient) sendJSON(v any) error {
	c.writeMu.Lock()
	defer c.writeMu.Unlock()
	_ = c.conn.SetWriteDeadline(time.Now().Add(5 * time.Second))
	return c.conn.WriteJSON(v)
}

type roomInstance struct {
	serverID    string
	serverName  string
	hostAddress string
	roomCode    string
	state       string // "lobby" | "playing" | "closed"
	active      bool
	clients     []*roomClient
	messages    []models.RoomMessage
	logs        []models.ConsoleLogEntry
}

// RoomRuntime runs lightweight in-process WebSocket multiplayer lobbies for lan-room servers.
type RoomRuntime struct {
	dataDir string

	mu    sync.Mutex
	rooms map[string]*roomInstance
	subs  map[string]map[chan models.ConsoleLogEntry]struct{}
}

// NewRoomRuntime creates a RoomRuntime storing metadata backups under dataDir.
func NewRoomRuntime(dataDir string) *RoomRuntime {
	return &RoomRuntime{
		dataDir: dataDir,
		rooms:   make(map[string]*roomInstance),
		subs:    make(map[string]map[chan models.ConsoleLogEntry]struct{}),
	}
}

func (r *RoomRuntime) Mode() string { return models.RuntimeRoom }

func (r *RoomRuntime) ensureRoomLocked(srv *models.GameServer) *roomInstance {
	inst, ok := r.rooms[srv.ID]
	if !ok {
		inst = &roomInstance{
			serverID:    srv.ID,
			serverName:  srv.Name,
			hostAddress: srv.ConnectAddress,
			roomCode:    generateRoomCode(),
			state:       models.RoomStateLobby,
			active:      srv.Status == models.StatusRunning,
			clients:     []*roomClient{},
			messages:    []models.RoomMessage{},
			logs:        []models.ConsoleLogEntry{},
		}
		r.rooms[srv.ID] = inst
	} else {
		inst.serverName = srv.Name
		inst.hostAddress = srv.ConnectAddress
	}
	return inst
}

func (r *RoomRuntime) Start(_ context.Context, srv *models.GameServer) (string, error) {
	if srvDir, err := serverDataDir(r.dataDir, srv.ID); err == nil {
		_ = ensureServerSeedFiles(srvDir, srv)
	}
	r.mu.Lock()
	inst := r.ensureRoomLocked(srv)
	inst.active = true
	inst.state = models.RoomStateLobby
	code := inst.roomCode
	r.mu.Unlock()

	r.appendLog(srv.ID, models.LogSystem, fmt.Sprintf("LAN Room %q started (code: %s)", srv.Name, code))
	return "room-" + code, nil
}

func (r *RoomRuntime) Stop(_ context.Context, srv *models.GameServer) error {
	r.mu.Lock()
	inst := r.ensureRoomLocked(srv)
	inst.active = false
	inst.state = models.RoomStateClosed
	clients := append([]*roomClient(nil), inst.clients...)
	inst.clients = []*roomClient{}
	r.mu.Unlock()

	msg := models.RoomMessage{
		ID:        "msg_" + uuid.NewString()[:8],
		Sender:    "System",
		Text:      "Room closed by host.",
		Timestamp: time.Now().UTC(),
		Type:      "system",
	}
	for _, c := range clients {
		_ = c.sendJSON(map[string]any{
			"type":    "event",
			"state":   models.RoomStateClosed,
			"message": msg,
			"players": []models.RoomPlayer{},
		})
		_ = c.conn.Close()
	}
	r.appendLog(srv.ID, models.LogSystem, "LAN Room stopped.")
	return nil
}

func (r *RoomRuntime) Restart(ctx context.Context, srv *models.GameServer) error {
	if err := r.Stop(ctx, srv); err != nil {
		return err
	}
	_, err := r.Start(ctx, srv)
	return err
}

func (r *RoomRuntime) Remove(ctx context.Context, srv *models.GameServer) error {
	_ = r.Stop(ctx, srv)
	r.mu.Lock()
	delete(r.rooms, srv.ID)
	r.mu.Unlock()
	removeServerDiskData(r.dataDir, srv.ID)
	return nil
}

func (r *RoomRuntime) SendCommand(_ context.Context, srv *models.GameServer, command string) (string, error) {
	raw := strings.TrimSpace(command)
	if raw == "" {
		return "", errors.New("command cannot be empty")
	}
	r.appendLog(srv.ID, models.LogCmd, "> "+raw)

	fields := strings.Fields(raw)
	cmd := strings.ToLower(fields[0])
	args := fields[1:]

	var output string
	switch cmd {
	case "help":
		output = "LAN Room commands: help, list, say <msg>, start, reset, kick <player>"
	case "list":
		st := r.GetRoomState(srv)
		names := make([]string, 0, len(st.Players))
		for _, p := range st.Players {
			names = append(names, p.Name)
		}
		output = fmt.Sprintf("Room %s (%s) players (%d): %s", st.RoomCode, st.State, len(names), strings.Join(names, ", "))
	case "say":
		text := strings.TrimSpace(strings.TrimPrefix(raw, fields[0]))
		msg := r.broadcastRoomMessage(srv, "Server", text, "system")
		output = "[Room] " + msg.Text
	case "start":
		r.setRoomState(srv, models.RoomStatePlaying, "Game session started by console.")
		output = "Room state set to playing"
	case "reset":
		r.resetRoom(srv)
		output = "Room reset to lobby"
	case "kick":
		if len(args) < 1 {
			output = "Usage: kick <player>"
		} else if r.kickPlayer(srv.ID, args[0]) {
			output = fmt.Sprintf("Kicked %s from room", args[0])
		} else {
			output = fmt.Sprintf("Player %s not found in room", args[0])
		}
	default:
		output = fmt.Sprintf("Unknown room command %q. Type 'help'.", cmd)
	}
	r.appendLog(srv.ID, models.LogInfo, output)
	return output, nil
}

func (r *RoomRuntime) GetMetrics(_ context.Context, srv *models.GameServer) (models.MetricsPoint, error) {
	r.mu.Lock()
	inst := r.ensureRoomLocked(srv)
	count := len(inst.clients)
	active := inst.active && srv.Status == models.StatusRunning
	r.mu.Unlock()

	mem := 0.0
	cpu := 0.0
	tps := 0.0
	if active {
		mem = 24.0 + float64(count)*2.5
		cpu = 0.6 + float64(count)*0.4
		tps = 20.0
	}
	return models.MetricsPoint{
		Timestamp:     time.Now().UTC(),
		CPUPercent:    round2(cpu),
		MemoryUsedMb:  round2(mem),
		MemoryLimitMb: srv.MemoryLimitMb,
		OnlinePlayers: count,
		TPS:           tps,
	}, nil
}

func (r *RoomRuntime) GetPlayers(_ context.Context, srv *models.GameServer) ([]models.OnlinePlayer, error) {
	r.mu.Lock()
	defer r.mu.Unlock()
	inst := r.ensureRoomLocked(srv)
	out := make([]models.OnlinePlayer, 0, len(inst.clients))
	for _, c := range inst.clients {
		out = append(out, models.OnlinePlayer{
			Name:     c.player.Name,
			UUID:     c.player.ID,
			JoinedAt: c.player.JoinedAt,
			PingMs:   8,
			IsOp:     c.player.IsHost,
		})
	}
	return out, nil
}

func (r *RoomRuntime) GetLogs(_ context.Context, srv *models.GameServer, tail int) ([]models.ConsoleLogEntry, error) {
	if tail <= 0 {
		tail = 100
	}
	r.mu.Lock()
	defer r.mu.Unlock()
	inst := r.ensureRoomLocked(srv)
	if len(inst.logs) == 0 {
		return []models.ConsoleLogEntry{}, nil
	}
	start := 0
	if len(inst.logs) > tail {
		start = len(inst.logs) - tail
	}
	out := make([]models.ConsoleLogEntry, len(inst.logs)-start)
	copy(out, inst.logs[start:])
	return out, nil
}

func (r *RoomRuntime) SubscribeLogs(serverID string) (<-chan models.ConsoleLogEntry, func()) {
	ch := make(chan models.ConsoleLogEntry, 64)
	r.mu.Lock()
	if r.subs[serverID] == nil {
		r.subs[serverID] = make(map[chan models.ConsoleLogEntry]struct{})
	}
	r.subs[serverID][ch] = struct{}{}
	r.mu.Unlock()

	return ch, func() {
		r.mu.Lock()
		if s := r.subs[serverID]; s != nil {
			delete(s, ch)
			if len(s) == 0 {
				delete(r.subs, serverID)
			}
		}
		r.mu.Unlock()
	}
}

func (r *RoomRuntime) CreateBackup(_ context.Context, srv *models.GameServer, label string) (models.BackupRecord, error) {
	return createTarGzBackup(r.dataDir, srv, label)
}

func (r *RoomRuntime) RestoreBackup(_ context.Context, srv *models.GameServer, backup models.BackupRecord) error {
	return restoreTarGzBackup(r.dataDir, srv, backup)
}

// GetRoomState returns a snapshot suitable for GET /api/v1/rooms/{serverId}.
func (r *RoomRuntime) GetRoomState(srv *models.GameServer) models.RoomStateResponse {
	r.mu.Lock()
	defer r.mu.Unlock()
	inst := r.ensureRoomLocked(srv)
	return snapshotLocked(inst)
}

// ServeRoomWS handles a live WebSocket lobby participant connection.
func (r *RoomRuntime) ServeRoomWS(srv *models.GameServer, conn *websocket.Conn, playerName string) {
	name := strings.TrimSpace(playerName)
	if name == "" {
		name = "Guest-" + uuid.NewString()[:4]
	}

	now := time.Now().UTC()
	client := &roomClient{
		player: models.RoomPlayer{
			ID:       "ply_" + uuid.NewString()[:8],
			Name:     name,
			JoinedAt: now,
		},
		conn: conn,
	}

	r.mu.Lock()
	inst := r.ensureRoomLocked(srv)
	if !inst.active {
		inst.active = true
		inst.state = models.RoomStateLobby
	}
	if len(inst.clients) == 0 {
		client.player.IsHost = true
	}
	inst.clients = append(inst.clients, client)
	joinMsg := models.RoomMessage{
		ID:        "msg_" + uuid.NewString()[:8],
		Sender:    "System",
		Text:      fmt.Sprintf("%s joined the room.", client.player.Name),
		Timestamp: now,
		Type:      "system",
	}
	appendMessageLocked(inst, joinMsg)
	snap := snapshotLocked(inst)
	playersCopy := playersFromClientsLocked(inst.clients)
	recipients := append([]*roomClient(nil), inst.clients...)
	r.mu.Unlock()

	r.appendLog(srv.ID, models.LogInfo, fmt.Sprintf("[Room %s] %s joined", snap.RoomCode, client.player.Name))

	// Send initial snapshot to joining client.
	_ = client.sendJSON(map[string]any{
		"type":        "snapshot",
		"roomCode":    snap.RoomCode,
		"serverName":  snap.ServerName,
		"hostAddress": snap.HostAddress,
		"state":       snap.State,
		"players":     snap.Players,
		"messages":    snap.Messages,
	})

	// Broadcast join to all clients.
	broadcast(recipients, map[string]any{
		"type":    "join",
		"player":  client.player,
		"players": playersCopy,
		"message": joinMsg,
	})

	defer r.handleLeave(srv.ID, client)

	for {
		var frame struct {
			Type  string `json:"type"`
			Text  string `json:"text"`
			Ready *bool  `json:"ready"`
		}
		if err := conn.ReadJSON(&frame); err != nil {
			return
		}
		switch strings.ToLower(strings.TrimSpace(frame.Type)) {
		case "chat":
			text := strings.TrimSpace(frame.Text)
			if text == "" {
				continue
			}
			r.broadcastRoomMessage(srv, client.player.Name, text, "chat")
		case "ready":
			r.toggleReady(srv.ID, client.player.ID, frame.Ready)
		case "start":
			r.setRoomState(srv, models.RoomStatePlaying, fmt.Sprintf("%s started the game!", client.player.Name))
		case "reset":
			r.resetRoom(srv)
		case "ping":
			_ = client.sendJSON(map[string]any{"type": "pong"})
		}
	}
}

func (r *RoomRuntime) handleLeave(serverID string, client *roomClient) {
	_ = client.conn.Close()

	r.mu.Lock()
	inst, ok := r.rooms[serverID]
	if !ok {
		r.mu.Unlock()
		return
	}
	idx := -1
	for i, c := range inst.clients {
		if c == client {
			idx = i
			break
		}
	}
	if idx == -1 {
		r.mu.Unlock()
		return
	}
	inst.clients = append(inst.clients[:idx], inst.clients[idx+1:]...)
	if client.player.IsHost && len(inst.clients) > 0 {
		inst.clients[0].player.IsHost = true
	}
	leaveMsg := models.RoomMessage{
		ID:        "msg_" + uuid.NewString()[:8],
		Sender:    "System",
		Text:      fmt.Sprintf("%s left the room.", client.player.Name),
		Timestamp: time.Now().UTC(),
		Type:      "system",
	}
	appendMessageLocked(inst, leaveMsg)
	playersCopy := playersFromClientsLocked(inst.clients)
	recipients := append([]*roomClient(nil), inst.clients...)
	code := inst.roomCode
	r.mu.Unlock()

	r.appendLog(serverID, models.LogInfo, fmt.Sprintf("[Room %s] %s left", code, client.player.Name))
	broadcast(recipients, map[string]any{
		"type":    "leave",
		"player":  client.player,
		"players": playersCopy,
		"message": leaveMsg,
	})
}

func (r *RoomRuntime) toggleReady(serverID, playerID string, desired *bool) {
	r.mu.Lock()
	inst, ok := r.rooms[serverID]
	if !ok {
		r.mu.Unlock()
		return
	}
	var updated models.RoomPlayer
	found := false
	for _, c := range inst.clients {
		if c.player.ID == playerID {
			if desired != nil {
				c.player.IsReady = *desired
			} else {
				c.player.IsReady = !c.player.IsReady
			}
			updated = c.player
			found = true
			break
		}
	}
	if !found {
		r.mu.Unlock()
		return
	}
	playersCopy := playersFromClientsLocked(inst.clients)
	recipients := append([]*roomClient(nil), inst.clients...)
	r.mu.Unlock()

	broadcast(recipients, map[string]any{
		"type":    "ready",
		"player":  updated,
		"players": playersCopy,
	})
}

func (r *RoomRuntime) broadcastRoomMessage(srv *models.GameServer, sender, text, msgType string) models.RoomMessage {
	msg := models.RoomMessage{
		ID:        "msg_" + uuid.NewString()[:8],
		Sender:    sender,
		Text:      text,
		Timestamp: time.Now().UTC(),
		Type:      msgType,
	}
	r.mu.Lock()
	inst := r.ensureRoomLocked(srv)
	appendMessageLocked(inst, msg)
	recipients := append([]*roomClient(nil), inst.clients...)
	r.mu.Unlock()

	broadcast(recipients, map[string]any{
		"type":    "chat",
		"message": msg,
	})
	return msg
}

func (r *RoomRuntime) setRoomState(srv *models.GameServer, state, note string) {
	msg := models.RoomMessage{
		ID:        "msg_" + uuid.NewString()[:8],
		Sender:    "System",
		Text:      note,
		Timestamp: time.Now().UTC(),
		Type:      "event",
	}
	r.mu.Lock()
	inst := r.ensureRoomLocked(srv)
	inst.state = state
	appendMessageLocked(inst, msg)
	playersCopy := playersFromClientsLocked(inst.clients)
	recipients := append([]*roomClient(nil), inst.clients...)
	r.mu.Unlock()

	r.appendLog(srv.ID, models.LogSystem, fmt.Sprintf("[Room] %s", note))
	eventType := "event"
	if state == models.RoomStatePlaying {
		eventType = "start"
	}
	broadcast(recipients, map[string]any{
		"type":    eventType,
		"state":   state,
		"message": msg,
		"players": playersCopy,
	})
}

func (r *RoomRuntime) resetRoom(srv *models.GameServer) {
	msg := models.RoomMessage{
		ID:        "msg_" + uuid.NewString()[:8],
		Sender:    "System",
		Text:      "Lobby reset. Ready up for the next round!",
		Timestamp: time.Now().UTC(),
		Type:      "event",
	}
	r.mu.Lock()
	inst := r.ensureRoomLocked(srv)
	inst.state = models.RoomStateLobby
	for _, c := range inst.clients {
		c.player.IsReady = false
	}
	appendMessageLocked(inst, msg)
	playersCopy := playersFromClientsLocked(inst.clients)
	recipients := append([]*roomClient(nil), inst.clients...)
	r.mu.Unlock()

	broadcast(recipients, map[string]any{
		"type":    "event",
		"state":   models.RoomStateLobby,
		"message": msg,
		"players": playersCopy,
	})
}

func (r *RoomRuntime) kickPlayer(serverID, name string) bool {
	r.mu.Lock()
	inst, ok := r.rooms[serverID]
	if !ok {
		r.mu.Unlock()
		return false
	}
	for _, c := range inst.clients {
		if strings.EqualFold(c.player.Name, name) {
			_ = c.conn.Close()
			r.mu.Unlock()
			return true
		}
	}
	r.mu.Unlock()
	return false
}

func (r *RoomRuntime) appendLog(serverID, level, msg string) {
	entry := models.ConsoleLogEntry{
		ID:        "log_" + uuid.NewString()[:8],
		Timestamp: time.Now().UTC(),
		Level:     level,
		Message:   msg,
	}
	r.mu.Lock()
	inst, ok := r.rooms[serverID]
	if ok {
		inst.logs = append(inst.logs, entry)
		if len(inst.logs) > 500 {
			inst.logs = inst.logs[len(inst.logs)-500:]
		}
	}
	subs := make([]chan models.ConsoleLogEntry, 0, len(r.subs[serverID]))
	for ch := range r.subs[serverID] {
		subs = append(subs, ch)
	}
	r.mu.Unlock()

	for _, ch := range subs {
		select {
		case ch <- entry:
		default:
		}
	}
}

func appendMessageLocked(inst *roomInstance, msg models.RoomMessage) {
	inst.messages = append(inst.messages, msg)
	if len(inst.messages) > 200 {
		inst.messages = inst.messages[len(inst.messages)-200:]
	}
}

func playersFromClientsLocked(clients []*roomClient) []models.RoomPlayer {
	out := make([]models.RoomPlayer, len(clients))
	for i, c := range clients {
		out[i] = c.player
	}
	return out
}

func snapshotLocked(inst *roomInstance) models.RoomStateResponse {
	msgs := make([]models.RoomMessage, len(inst.messages))
	copy(msgs, inst.messages)
	return models.RoomStateResponse{
		RoomCode:    inst.roomCode,
		ServerName:  inst.serverName,
		HostAddress: inst.hostAddress,
		Players:     playersFromClientsLocked(inst.clients),
		State:       inst.state,
		Messages:    msgs,
	}
}

func broadcast(clients []*roomClient, payload any) {
	for _, c := range clients {
		_ = c.sendJSON(payload)
	}
}

func generateRoomCode() string {
	var sb strings.Builder
	sb.Grow(6)
	max := big.NewInt(int64(len(roomCodeAlphabet)))
	for range 6 {
		n, err := rand.Int(rand.Reader, max)
		if err != nil {
			sb.WriteByte(roomCodeAlphabet[0])
			continue
		}
		sb.WriteByte(roomCodeAlphabet[n.Int64()])
	}
	return sb.String()
}
