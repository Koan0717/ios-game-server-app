package monitor

import (
	"context"
	"testing"
	"time"

	"github.com/koan0717/ios-game-server-app/backend/internal/models"
	"github.com/koan0717/ios-game-server-app/backend/internal/runtime"
	"github.com/koan0717/ios-game-server-app/backend/internal/store"
)

func setupTestMonitor(t *testing.T) (*store.Store, *runtime.Manager, *Monitor) {
	t.Helper()
	dataDir := t.TempDir()
	mgr := runtime.NewManager("mock", "/nonexistent/docker.sock", dataDir)
	st, err := store.Open(store.Options{
		DataDir:         dataDir,
		Port:            "8080",
		PublicHost:      "127.0.0.1",
		DockerAvailable: false,
		RuntimeMode:     mgr.ContainerMode(),
	})
	if err != nil {
		t.Fatalf("open store: %v", err)
	}
	mon := New(st, mgr, 20*time.Millisecond)
	return st, mgr, mon
}

func TestInQuietHours(t *testing.T) {
	cases := []struct {
		hour, start, end int
		want             bool
	}{
		{3, 2, 7, true},
		{2, 2, 7, true},
		{7, 2, 7, false},
		{1, 2, 7, false},
		{23, 23, 7, true},
		{0, 23, 7, true},
		{6, 23, 7, true},
		{7, 23, 7, false},
		{15, 23, 7, false},
		{12, 5, 5, false}, // equal start/end is no-op
	}
	for _, tc := range cases {
		if got := InQuietHours(tc.hour, tc.start, tc.end); got != tc.want {
			t.Errorf("InQuietHours(%d, %d, %d) = %v, want %v", tc.hour, tc.start, tc.end, got, tc.want)
		}
	}
}

func TestAutoSleepIdleTimeout(t *testing.T) {
	st, mgr, mon := setupTestMonitor(t)
	ctx := context.Background()

	baseTime := time.Date(2026, 12, 21, 14, 0, 0, 0, time.UTC)
	mon.SetNowFunc(func() time.Time { return baseTime })

	srv, err := st.CreateServer(models.GameServer{
		ID:            "srv_idle",
		Name:          "Idle MC",
		TemplateID:    "minecraft-java",
		TemplateName:  "Minecraft Java Edition",
		Category:      "sandbox",
		HostID:        store.LocalHostID,
		Status:        models.StatusRunning,
		RuntimeType:   models.RuntimeMock,
		Port:          25565,
		Protocol:      "tcp",
		DockerImage:   "itzg/minecraft-server",
		DockerTag:     "latest",
		MaxPlayers:    20,
		MemoryLimitMb: 2048,
		Config: models.ServerConfig{
			AutoSleep: models.AutoSleepConfig{
				Enabled:     true,
				IdleMinutes: 15,
			},
		},
		LastActivityAt: baseTime,
	})
	if err != nil {
		t.Fatalf("create server: %v", err)
	}
	if _, err := mgr.Mock().Start(ctx, &srv); err != nil {
		t.Fatalf("start mock: %v", err)
	}

	subCh, unsub := mon.Subscribe(srv.ID)
	defer unsub()

	// With players online, server must stay running even past idleMinutes.
	mon.SetNowFunc(func() time.Time { return baseTime.Add(30 * time.Minute) })
	mon.Tick(ctx)
	got, _ := st.GetServer(srv.ID)
	if got.Status != models.StatusRunning {
		t.Fatalf("expected server with online players to stay running, got %s", got.Status)
	}

	// Remove all players; activity was just refreshed to +30m, so +40m (10m idle) should stay running.
	mgr.Mock().SetPlayers(srv.ID, nil)
	mon.SetNowFunc(func() time.Time { return baseTime.Add(40 * time.Minute) })
	mon.Tick(ctx)
	got, _ = st.GetServer(srv.ID)
	if got.Status != models.StatusRunning {
		t.Fatalf("expected server idle for 10m (<15m) to stay running, got %s", got.Status)
	}

	// Advance to +46m (16m idle >= 15m): server should sleep.
	mon.SetNowFunc(func() time.Time { return baseTime.Add(46 * time.Minute) })
	mon.Tick(ctx)
	got, _ = st.GetServer(srv.ID)
	if got.Status != models.StatusSleeping {
		t.Fatalf("expected server to transition to sleeping, got %s", got.Status)
	}

	// Confirm WS subscriber received status=sleeping event.
	sawSleeping := false
	for {
		select {
		case ev := <-subCh:
			if ev.Type == "status" && ev.Status == models.StatusSleeping {
				sawSleeping = true
			}
		default:
			if !sawSleeping {
				t.Fatalf("expected status=sleeping event on subscriber channel")
			}
			return
		}
	}
}

func TestAutoSleepQuietHoursSchedule(t *testing.T) {
	st, mgr, mon := setupTestMonitor(t)
	ctx := context.Background()

	srv, err := st.CreateServer(models.GameServer{
		ID:            "srv_sched",
		Name:          "Scheduled Valheim",
		TemplateID:    "valheim",
		TemplateName:  "Valheim",
		Category:      "survival",
		HostID:        store.LocalHostID,
		Status:        models.StatusRunning,
		RuntimeType:   models.RuntimeMock,
		Port:          2456,
		Protocol:      "udp",
		MemoryLimitMb: 4096,
		Config: models.ServerConfig{
			AutoSleep: models.AutoSleepConfig{
				Enabled:         false,
				ScheduleEnabled: true,
				SleepStartHour:  23,
				SleepEndHour:    7,
			},
		},
		LastActivityAt: time.Date(2026, 12, 21, 15, 0, 0, 0, time.UTC),
	})
	if err != nil {
		t.Fatalf("create server: %v", err)
	}
	_, _ = mgr.Mock().Start(ctx, &srv)
	mgr.Mock().SetPlayers(srv.ID, nil)

	// Outside quiet hours (15:00): stays running.
	mon.SetNowFunc(func() time.Time { return time.Date(2026, 12, 21, 15, 0, 0, 0, time.UTC) })
	mon.Tick(ctx)
	got, _ := st.GetServer(srv.ID)
	if got.Status != models.StatusRunning {
		t.Fatalf("expected running outside quiet hours, got %s", got.Status)
	}

	// Inside overnight quiet hours (01:30): sleeps.
	mon.SetNowFunc(func() time.Time { return time.Date(2026, 12, 22, 1, 30, 0, 0, time.UTC) })
	mon.Tick(ctx)
	got, _ = st.GetServer(srv.ID)
	if got.Status != models.StatusSleeping {
		t.Fatalf("expected sleeping inside quiet hours, got %s", got.Status)
	}
}

func TestMetricsRingBufferCappedAt60(t *testing.T) {
	st, mgr, mon := setupTestMonitor(t)
	ctx := context.Background()

	srv, err := st.CreateServer(models.GameServer{
		ID:            "srv_ring",
		Name:          "Ring Test",
		TemplateID:    "factorio",
		TemplateName:  "Factorio",
		Category:      "factory",
		HostID:        store.LocalHostID,
		Status:        models.StatusRunning,
		RuntimeType:   models.RuntimeMock,
		Port:          34197,
		Protocol:      "udp",
		MemoryLimitMb: 2048,
		MaxPlayers:    16,
		LastActivityAt: time.Now().UTC(),
	})
	if err != nil {
		t.Fatalf("create server: %v", err)
	}
	_, _ = mgr.Mock().Start(ctx, &srv)

	for range 75 {
		mon.Tick(ctx)
	}
	_, hist, _ := mon.GetSnapshot(srv.ID, 2048)
	if len(hist) != MaxHistoryPoints {
		t.Fatalf("expected history ring buffer length %d, got %d", MaxHistoryPoints, len(hist))
	}
}
