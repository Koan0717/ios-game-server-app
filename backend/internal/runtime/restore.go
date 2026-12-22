package runtime

import (
	"context"
	"log"
	"time"

	"github.com/koan0717/ios-game-server-app/backend/internal/models"
	"github.com/koan0717/ios-game-server-app/backend/internal/store"
)

// RestoreServers reconciles persisted server status with the freshly started
// runtimes. Mock runtime state lives only in memory, so after a backend restart
// a server saved as "running" has no live runtime and rejects commands with
// "server is not running". For servers handled by the mock runtime:
//
//   - running           -> runtime is started again, status stays running
//   - starting/stopping -> transient states cannot survive a restart; set to stopped
//
// Servers handled by other runtimes (docker, native, room) are left untouched.
// It returns the number of servers that were restored or corrected.
func RestoreServers(ctx context.Context, st *store.Store, mgr *Manager) int {
	changed := 0
	for _, srv := range st.ListServers("", "", "") {
		srv := srv
		if mgr.ForServer(&srv) != ServerRuntime(mgr.Mock()) {
			continue
		}
		switch srv.Status {
		case models.StatusRunning:
			cid, err := mgr.Mock().Start(ctx, &srv)
			if err != nil {
				log.Printf("restore: failed to restart mock server %s: %v", srv.ID, err)
				_, _ = st.UpdateServer(srv.ID, func(cur *models.GameServer) {
					cur.Status = models.StatusError
				})
				changed++
				continue
			}
			now := time.Now().UTC()
			_, _ = st.UpdateServer(srv.ID, func(cur *models.GameServer) {
				cur.Status = models.StatusRunning
				cur.ContainerID = cid
				// Avoid an immediate auto-sleep caused by pre-restart idle time.
				cur.LastActivityAt = now
			})
			log.Printf("restore: mock server %s (%s) restored to running", srv.ID, srv.Name)
			changed++
		case models.StatusStarting, models.StatusStopping:
			_, _ = st.UpdateServer(srv.ID, func(cur *models.GameServer) {
				cur.Status = models.StatusStopped
				cur.CPUPercent = 0
				cur.MemoryUsedMb = 0
				cur.OnlinePlayers = 0
			})
			log.Printf("restore: server %s was %s at shutdown; marked stopped", srv.ID, srv.Status)
			changed++
		}
	}
	return changed
}
