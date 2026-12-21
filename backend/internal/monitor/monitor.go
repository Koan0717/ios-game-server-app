package monitor

import (
	"context"
	"log"
	"sync"
	"time"

	"github.com/koan0717/ios-game-server-app/backend/internal/models"
	"github.com/koan0717/ios-game-server-app/backend/internal/runtime"
	"github.com/koan0717/ios-game-server-app/backend/internal/store"
)

const (
	DefaultInterval  = 3 * time.Second
	MaxHistoryPoints = 60
)

// EventSubscriber receives live metrics and status events for a server console.
type EventSubscriber struct {
	Ch chan models.ConsoleEvent
}

// Monitor runs a periodic background collector keeping a 60-point metrics ring buffer
// per server, broadcasting live events to WS console subscribers, and enforcing Auto-Sleep.
type Monitor struct {
	store    *store.Store
	mgr      *runtime.Manager
	interval time.Duration
	nowFunc  func() time.Time

	mu      sync.RWMutex
	history map[string][]models.MetricsPoint
	latest  map[string]models.MetricsPoint
	players map[string][]models.OnlinePlayer
	subs    map[string]map[chan models.ConsoleEvent]struct{}

	ctx    context.Context
	cancel context.CancelFunc
	wg     sync.WaitGroup
}

// New creates a Monitor. Passing interval <= 0 uses DefaultInterval (3s).
func New(st *store.Store, mgr *runtime.Manager, interval time.Duration) *Monitor {
	if interval <= 0 {
		interval = DefaultInterval
	}
	ctx, cancel := context.WithCancel(context.Background())
	return &Monitor{
		store:    st,
		mgr:      mgr,
		interval: interval,
		nowFunc:  func() time.Time { return time.Now().UTC() },
		history:  make(map[string][]models.MetricsPoint),
		latest:   make(map[string]models.MetricsPoint),
		players:  make(map[string][]models.OnlinePlayer),
		subs:     make(map[string]map[chan models.ConsoleEvent]struct{}),
		ctx:      ctx,
		cancel:   cancel,
	}
}

// SetNowFunc overrides the clock used for Auto-Sleep checks (useful in tests).
func (m *Monitor) SetNowFunc(fn func() time.Time) {
	m.mu.Lock()
	defer m.mu.Unlock()
	m.nowFunc = fn
}

// Start launches the background ticker goroutine.
func (m *Monitor) Start() {
	m.wg.Add(1)
	go func() {
		defer m.wg.Done()
		ticker := time.NewTicker(m.interval)
		defer ticker.Stop()
		for {
			select {
			case <-m.ctx.Done():
				return
			case <-ticker.C:
				m.Tick(m.ctx)
			}
		}
	}()
}

// Stop cancels the background ticker and waits for it to exit cleanly.
func (m *Monitor) Stop() {
	m.cancel()
	m.wg.Wait()
}

// Tick performs one metrics collection + Auto-Sleep evaluation sweep across all servers.
func (m *Monitor) Tick(ctx context.Context) {
	servers := m.store.ListServers("", "", "")
	m.mu.RLock()
	now := m.nowFunc()
	m.mu.RUnlock()

	for i := range servers {
		srv := servers[i]
		rt := m.mgr.ForServer(&srv)

		point, err := rt.GetMetrics(ctx, &srv)
		if err != nil {
			continue
		}
		if point.Timestamp.IsZero() {
			point.Timestamp = now
		}

		players, err := rt.GetPlayers(ctx, &srv)
		if err != nil || players == nil {
			players = []models.OnlinePlayer{}
		}
		if srv.Status == models.StatusRunning {
			point.OnlinePlayers = len(players)
		} else {
			point.OnlinePlayers = 0
			players = []models.OnlinePlayer{}
		}

		m.recordSample(srv.ID, point, players)

		_, _ = m.store.UpdateServerRuntimeFields(srv.ID, func(s *models.GameServer) {
			s.CPUPercent = point.CPUPercent
			s.MemoryUsedMb = point.MemoryUsedMb
			s.OnlinePlayers = point.OnlinePlayers
			if point.OnlinePlayers > 0 && s.Status == models.StatusRunning {
				s.LastActivityAt = now
			}
		})

		m.broadcastEvent(srv.ID, models.ConsoleEvent{
			Type:    "metrics",
			Data:    &point,
			Players: players,
		})

		if srv.Status == models.StatusRunning {
			m.evaluateAutoSleep(ctx, &srv, rt, len(players), now)
		}
	}
}

func (m *Monitor) evaluateAutoSleep(ctx context.Context, srv *models.GameServer, rt runtime.ServerRuntime, onlinePlayers int, now time.Time) {
	if onlinePlayers > 0 {
		return
	}

	cfg := srv.Config.AutoSleep
	reason := ""

	if cfg.Enabled && cfg.IdleMinutes > 0 {
		lastActive := srv.LastActivityAt
		if lastActive.IsZero() {
			lastActive = srv.UpdatedAt
		}
		if now.Sub(lastActive) >= time.Duration(cfg.IdleMinutes)*time.Minute {
			reason = "idle timeout"
		}
	}

	if reason == "" && cfg.ScheduleEnabled {
		if InQuietHours(now.Hour(), cfg.SleepStartHour, cfg.SleepEndHour) {
			reason = "quiet-hours schedule"
		}
	}

	if reason == "" {
		return
	}

	log.Printf("auto-sleep: putting server %s (%s) to sleep due to %s", srv.ID, srv.Name, reason)
	if err := rt.Stop(ctx, srv); err != nil {
		log.Printf("auto-sleep: failed stopping %s: %v", srv.ID, err)
		return
	}

	_, err := m.store.UpdateServer(srv.ID, func(s *models.GameServer) {
		s.Status = models.StatusSleeping
		s.CPUPercent = 0
		s.MemoryUsedMb = 0
		s.OnlinePlayers = 0
	})
	if err != nil {
		log.Printf("auto-sleep: failed updating %s status: %v", srv.ID, err)
		return
	}

	m.BroadcastStatus(srv.ID, models.StatusSleeping)
}

// InQuietHours reports whether hour (0-23) falls inside [startHour, endHour),
// properly handling overnight wrap-around (e.g. 23 -> 7). Equal hours return false.
func InQuietHours(hour, startHour, endHour int) bool {
	hour = ((hour % 24) + 24) % 24
	startHour = ((startHour % 24) + 24) % 24
	endHour = ((endHour % 24) + 24) % 24
	if startHour == endHour {
		return false
	}
	if startHour < endHour {
		return hour >= startHour && hour < endHour
	}
	return hour >= startHour || hour < endHour
}

// GetSnapshot returns the latest MetricsPoint, history ring buffer copy, and online players.
func (m *Monitor) GetSnapshot(serverID string, fallbackLimitMb int) (models.MetricsPoint, []models.MetricsPoint, []models.OnlinePlayer) {
	m.mu.RLock()
	defer m.mu.RUnlock()

	histSrc := m.history[serverID]
	hist := make([]models.MetricsPoint, len(histSrc))
	copy(hist, histSrc)

	cur, ok := m.latest[serverID]
	if !ok {
		cur = models.MetricsPoint{
			Timestamp:     m.nowFunc(),
			MemoryLimitMb: fallbackLimitMb,
		}
	}

	plySrc := m.players[serverID]
	ply := make([]models.OnlinePlayer, len(plySrc))
	copy(ply, plySrc)
	return cur, hist, ply
}

// Subscribe registers a listener for live metrics and status ConsoleEvents.
func (m *Monitor) Subscribe(serverID string) (<-chan models.ConsoleEvent, func()) {
	ch := make(chan models.ConsoleEvent, 64)
	m.mu.Lock()
	if m.subs[serverID] == nil {
		m.subs[serverID] = make(map[chan models.ConsoleEvent]struct{})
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

// BroadcastStatus pushes a status change event to all WS subscribers for serverID.
func (m *Monitor) BroadcastStatus(serverID, status string) {
	m.broadcastEvent(serverID, models.ConsoleEvent{
		Type:   "status",
		Status: status,
	})
}

// RemoveServer clears cached metrics history when a server is deleted.
func (m *Monitor) RemoveServer(serverID string) {
	m.mu.Lock()
	delete(m.history, serverID)
	delete(m.latest, serverID)
	delete(m.players, serverID)
	m.mu.Unlock()
}

func (m *Monitor) recordSample(serverID string, point models.MetricsPoint, players []models.OnlinePlayer) {
	m.mu.Lock()
	defer m.mu.Unlock()
	buf := append(m.history[serverID], point)
	if len(buf) > MaxHistoryPoints {
		buf = buf[len(buf)-MaxHistoryPoints:]
	}
	m.history[serverID] = buf
	m.latest[serverID] = point
	cp := make([]models.OnlinePlayer, len(players))
	copy(cp, players)
	m.players[serverID] = cp
}

func (m *Monitor) broadcastEvent(serverID string, ev models.ConsoleEvent) {
	m.mu.RLock()
	subs := make([]chan models.ConsoleEvent, 0, len(m.subs[serverID]))
	for ch := range m.subs[serverID] {
		subs = append(subs, ch)
	}
	m.mu.RUnlock()

	for _, ch := range subs {
		select {
		case ch <- ev:
		default:
		}
	}
}
