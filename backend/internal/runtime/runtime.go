package runtime

import (
	"context"

	"github.com/koan0717/ios-game-server-app/backend/internal/models"
)

// ServerRuntime defines lifecycle, console, metrics, and backup operations
// implemented by DockerRuntime, MockRuntime, and RoomRuntime.
type ServerRuntime interface {
	Start(ctx context.Context, srv *models.GameServer) (containerID string, err error)
	Stop(ctx context.Context, srv *models.GameServer) error
	Restart(ctx context.Context, srv *models.GameServer) error
	Remove(ctx context.Context, srv *models.GameServer) error
	SendCommand(ctx context.Context, srv *models.GameServer, command string) (output string, err error)
	GetMetrics(ctx context.Context, srv *models.GameServer) (models.MetricsPoint, error)
	GetPlayers(ctx context.Context, srv *models.GameServer) ([]models.OnlinePlayer, error)
	GetLogs(ctx context.Context, srv *models.GameServer, tail int) ([]models.ConsoleLogEntry, error)
	SubscribeLogs(serverID string) (<-chan models.ConsoleLogEntry, func())
	CreateBackup(ctx context.Context, srv *models.GameServer, label string) (models.BackupRecord, error)
	RestoreBackup(ctx context.Context, srv *models.GameServer, backup models.BackupRecord) error
	Mode() string
}

// ConfigSyncer is optionally implemented by runtimes that mirror whitelist/config changes in memory.
type ConfigSyncer interface {
	SyncConfig(srv *models.GameServer)
}
