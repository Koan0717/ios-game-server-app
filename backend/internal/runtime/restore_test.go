package runtime

import (
	"context"
	"strings"
	"testing"
	"time"

	"github.com/koan0717/ios-game-server-app/backend/internal/models"
	"github.com/koan0717/ios-game-server-app/backend/internal/store"
)

func openRestoreStore(t *testing.T, dir string) *store.Store {
	t.Helper()
	st, err := store.Open(store.Options{DataDir: dir, Port: "8080", PublicHost: "127.0.0.1", RuntimeMode: "mock"})
	if err != nil {
		t.Fatalf("open store: %v", err)
	}
	return st
}

// A server saved as running must accept commands again after a backend restart.
func TestRestoreServersRevivesRunningMockServer(t *testing.T) {
	dir := t.TempDir()
	ctx := context.Background()

	mgr1 := NewManager("mock", "/nonexistent/docker.sock", dir)
	st1 := openRestoreStore(t, dir)
	srv, err := st1.CreateServer(models.GameServer{
		ID: "srv_restore", Name: "Restore", TemplateID: "minecraft-java",
		RuntimeType: models.RuntimeMock, Status: models.StatusStopped,
		CreatedAt: time.Now().UTC(), UpdatedAt: time.Now().UTC(),
	})
	if err != nil {
		t.Fatalf("create server: %v", err)
	}
	cid, err := mgr1.Mock().Start(ctx, &srv)
	if err != nil {
		t.Fatalf("start: %v", err)
	}
	if _, err := st1.UpdateServer(srv.ID, func(s *models.GameServer) {
		s.Status = models.StatusRunning
		s.ContainerID = cid
	}); err != nil {
		t.Fatal(err)
	}

	// Simulate restart: fresh runtime manager (empty in-memory state) + reloaded store.
	mgr2 := NewManager("mock", "/nonexistent/docker.sock", dir)
	st2 := openRestoreStore(t, dir)
	cur, _ := st2.GetServer(srv.ID)
	if cur.Status != models.StatusRunning {
		t.Fatalf("precondition: want running on disk, got %s", cur.Status)
	}
	if _, err := mgr2.Mock().SendCommand(ctx, &cur, "list"); err == nil || !strings.Contains(err.Error(), "not running") {
		t.Fatalf("precondition: expected 'not running' before restore, got %v", err)
	}

	if n := RestoreServers(ctx, st2, mgr2); n != 1 {
		t.Fatalf("restored = %d, want 1", n)
	}
	cur, _ = st2.GetServer(srv.ID)
	if cur.Status != models.StatusRunning || cur.ContainerID == "" {
		t.Fatalf("after restore: status=%s containerID=%q", cur.Status, cur.ContainerID)
	}
	if _, err := mgr2.Mock().SendCommand(ctx, &cur, "list"); err != nil {
		t.Fatalf("command after restore failed: %v", err)
	}
}

// Transient states cannot survive a restart and must be corrected to stopped;
// stopped servers stay stopped.
func TestRestoreServersCorrectsTransientAndKeepsStopped(t *testing.T) {
	dir := t.TempDir()
	ctx := context.Background()
	st := openRestoreStore(t, dir)
	for id, status := range map[string]string{
		"srv_a": models.StatusStarting, "srv_b": models.StatusStopping, "srv_c": models.StatusStopped,
	} {
		if _, err := st.CreateServer(models.GameServer{
			ID: id, Name: id, TemplateID: "minecraft-java", RuntimeType: models.RuntimeMock, Status: status,
		}); err != nil {
			t.Fatal(err)
		}
	}
	mgr := NewManager("mock", "/nonexistent/docker.sock", dir)
	RestoreServers(ctx, st, mgr)
	for _, id := range []string{"srv_a", "srv_b", "srv_c"} {
		got, _ := st.GetServer(id)
		if got.Status != models.StatusStopped {
			t.Errorf("%s status = %s, want stopped", id, got.Status)
		}
	}
	srv, _ := st.GetServer("srv_c")
	if _, err := mgr.Mock().SendCommand(ctx, &srv, "list"); err == nil {
		t.Error("stopped server must not accept commands")
	}
}
