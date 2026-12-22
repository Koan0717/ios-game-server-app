package runtime

import (
	"context"
	"log"

	"github.com/koan0717/ios-game-server-app/backend/internal/models"
)

// Manager routes servers to RoomRuntime (for lan-room), NativeRuntime (for native mode),
// DockerRuntime (when enabled and reachable), or MockRuntime.
type Manager struct {
	docker          *DockerRuntime
	mock            *MockRuntime
	room            *RoomRuntime
	native          *NativeRuntime
	containerMode   string // "docker" | "mock" | "native"
	dockerAvailable bool
}

// NewManager selects the active container runtime based on requestedMode ("auto"|"docker"|"mock"|"native").
func NewManager(requestedMode, dockerSock, dataDir string) *Manager {
	dockerRT := NewDockerRuntime(dockerSock, dataDir)
	mockRT := NewMockRuntime(dataDir)
	roomRT := NewRoomRuntime(dataDir)
	nativeRT := NewNativeRuntime(dataDir)

	dockerAvailable := false
	if requestedMode != "native" {
		if err := dockerRT.Ping(context.Background()); err == nil {
			dockerAvailable = true
		} else if requestedMode == "docker" {
			log.Printf("warning: RUNTIME_MODE=docker requested but Docker socket %s ping failed: %v", dockerSock, err)
		}
	}

	containerMode := models.RuntimeMock
	switch requestedMode {
	case "docker":
		containerMode = models.RuntimeDocker
	case "mock":
		containerMode = models.RuntimeMock
	case "native":
		containerMode = models.RuntimeNative
	default: // "auto"
		if dockerAvailable {
			containerMode = models.RuntimeDocker
		} else {
			containerMode = models.RuntimeMock
		}
	}

	return &Manager{
		docker:          dockerRT,
		mock:            mockRT,
		room:            roomRT,
		native:          nativeRT,
		containerMode:   containerMode,
		dockerAvailable: dockerAvailable,
	}
}

// ContainerMode returns "docker", "mock", or "native" for non-room templates.
func (m *Manager) ContainerMode() string {
	return m.containerMode
}

// DockerAvailable reports whether the Docker daemon responded to /_ping at startup.
func (m *Manager) DockerAvailable() bool {
	return m.dockerAvailable
}

// RefreshDockerPing probes Docker live (used by health and local host ping).
func (m *Manager) RefreshDockerPing(ctx context.Context) bool {
	return m.docker.Ping(ctx) == nil
}

// Docker returns the underlying DockerRuntime (e.g. for /info queries).
func (m *Manager) Docker() *DockerRuntime { return m.docker }

// Mock returns the underlying MockRuntime.
func (m *Manager) Mock() *MockRuntime { return m.mock }

// Room returns the underlying RoomRuntime.
func (m *Manager) Room() *RoomRuntime { return m.room }

// Native returns the underlying NativeRuntime.
func (m *Manager) Native() *NativeRuntime { return m.native }

// ForServer returns the appropriate ServerRuntime for the given GameServer.
func (m *Manager) ForServer(srv *models.GameServer) ServerRuntime {
	if srv.TemplateID == "lan-room" || srv.RuntimeType == models.RuntimeRoom {
		return m.room
	}
	if srv.RuntimeType == models.RuntimeNative || m.containerMode == models.RuntimeNative {
		return m.native
	}
	if srv.RuntimeType == models.RuntimeMock {
		return m.mock
	}
	if srv.RuntimeType == models.RuntimeDocker {
		return m.docker
	}
	if m.containerMode == models.RuntimeDocker {
		return m.docker
	}
	return m.mock
}
