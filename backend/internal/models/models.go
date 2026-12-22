package models

import "time"

const (
	StatusStopped  = "stopped"
	StatusStarting = "starting"
	StatusRunning  = "running"
	StatusStopping = "stopping"
	StatusSleeping = "sleeping"
	StatusError    = "error"
)

const (
	RuntimeDocker = "docker"
	RuntimeMock   = "mock"
	RuntimeRoom   = "room"
	RuntimeNative = "native"
)

const (
	HostStatusOnline  = "online"
	HostStatusOffline = "offline"
	HostStatusUnknown = "unknown"
)

const (
	LogInfo   = "info"
	LogWarn   = "warn"
	LogError  = "error"
	LogCmd    = "cmd"
	LogSystem = "system"
)

const (
	RoomStateLobby   = "lobby"
	RoomStatePlaying = "playing"
	RoomStateClosed  = "closed"
)

// User represents an authenticated GameForge account.
type User struct {
	ID           string    `json:"id"`
	Email        string    `json:"email"`
	DisplayName  string    `json:"displayName"`
	PasswordHash string    `json:"-"`
	CreatedAt    time.Time `json:"createdAt"`
}

// HostNode represents a local or remote GameForge daemon host.
type HostNode struct {
	ID              string    `json:"id"`
	Name            string    `json:"name"`
	BaseURL         string    `json:"baseUrl"`
	APIKey          string    `json:"apiKey"`
	Region          string    `json:"region"`
	Tags            []string  `json:"tags"`
	IsLocal         bool      `json:"isLocal"`
	Status          string    `json:"status"`
	LatencyMs       int64     `json:"latencyMs"`
	DockerAvailable bool      `json:"dockerAvailable"`
	CreatedAt       time.Time `json:"createdAt"`
}

// HostPingResult is returned by POST /api/v1/hosts/{id}/ping.
type HostPingResult struct {
	Reachable       bool   `json:"reachable"`
	LatencyMs       int64  `json:"latencyMs"`
	RuntimeMode     string `json:"runtimeMode"`
	DockerAvailable bool   `json:"dockerAvailable"`
	Error           string `json:"error,omitempty"`
}

// HealthResponse is returned by GET /api/v1/health.
type HealthResponse struct {
	Status          string `json:"status"`
	Version         string `json:"version"`
	RuntimeMode     string `json:"runtimeMode"`
	DockerAvailable bool   `json:"dockerAvailable"`
	Hostname        string `json:"hostname"`
	OS              string `json:"os"`
	Arch            string `json:"arch"`
	TotalMemoryMb   int64  `json:"totalMemoryMb"`
	CPUCores        int    `json:"cpuCores"`
	ActiveServers   int    `json:"activeServers"`
}

// ConfigFieldSpec describes a configurable template field for UI forms.
type ConfigFieldSpec struct {
	Key          string   `json:"key"`
	Label        string   `json:"label"`
	Type         string   `json:"type"` // "string" | "int" | "bool" | "select"
	DefaultValue any      `json:"defaultValue"`
	Options      []string `json:"options,omitempty"`
	Description  string   `json:"description"`
}

// GameTemplate defines a deployable game server blueprint.
type GameTemplate struct {
	ID                  string            `json:"id"`
	Name                string            `json:"name"`
	Category            string            `json:"category"` // "sandbox" | "survival" | "factory" | "custom" | "lan"
	Description         string            `json:"description"`
	IconKey             string            `json:"iconKey"`
	DockerImage         string            `json:"dockerImage"`
	DefaultTag          string            `json:"defaultTag"`
	DefaultPort         int               `json:"defaultPort"`
	Protocol            string            `json:"protocol"` // "tcp" | "udp" | "tcp+udp" | "ws"
	MinMemoryMb         int               `json:"minMemoryMb"`
	RecommendedMemoryMb int               `json:"recommendedMemoryMb"`
	DefaultMaxPlayers   int               `json:"defaultMaxPlayers"`
	SupportsRcon        bool              `json:"supportsRcon"`
	SupportsWhitelist   bool              `json:"supportsWhitelist"`
	ConfigFields        []ConfigFieldSpec `json:"configFields"`
	DefaultEnv          map[string]string `json:"defaultEnv"`
	DefaultProperties   map[string]string `json:"defaultProperties"`
}

// AutoSleepConfig configures idle timeout and quiet-hour sleeping.
type AutoSleepConfig struct {
	Enabled         bool `json:"enabled"`
	IdleMinutes     int  `json:"idleMinutes"`
	ScheduleEnabled bool `json:"scheduleEnabled"`
	SleepStartHour  int  `json:"sleepStartHour"`
	SleepEndHour    int  `json:"sleepEndHour"`
}

// ServerConfig holds mutable runtime and game configuration for a server.
type ServerConfig struct {
	Properties       map[string]string `json:"properties"`
	EnvVars          map[string]string `json:"envVars"`
	VolumeMounts     []string          `json:"volumeMounts"`
	StartupCommand   string            `json:"startupCommand"`
	WhitelistEnabled bool              `json:"whitelistEnabled"`
	Whitelist        []string          `json:"whitelist"`
	AutoSleep        AutoSleepConfig   `json:"autoSleep"`
}

// GameServer represents a managed game server instance.
type GameServer struct {
	ID             string       `json:"id"`
	Name           string       `json:"name"`
	TemplateID     string       `json:"templateId"`
	TemplateName   string       `json:"templateName"`
	Category       string       `json:"category"`
	HostID         string       `json:"hostId"`
	Status         string       `json:"status"`
	RuntimeType    string       `json:"runtimeType"`
	ContainerID    string       `json:"containerId"`
	ConnectAddress string       `json:"connectAddress"`
	Port           int          `json:"port"`
	Protocol       string       `json:"protocol"`
	DockerImage    string       `json:"dockerImage"`
	DockerTag      string       `json:"dockerTag"`
	MaxPlayers     int          `json:"maxPlayers"`
	OnlinePlayers  int          `json:"onlinePlayers"`
	MemoryLimitMb  int          `json:"memoryLimitMb"`
	CPULimitCores  float64      `json:"cpuLimitCores"`
	CPUPercent     float64      `json:"cpuPercent"`
	MemoryUsedMb   float64      `json:"memoryUsedMb"`
	Config         ServerConfig `json:"config"`
	LastActivityAt time.Time    `json:"lastActivityAt"`
	CreatedAt      time.Time    `json:"createdAt"`
	UpdatedAt      time.Time    `json:"updatedAt"`
}

// MetricsPoint represents one telemetry sample for a game server.
type MetricsPoint struct {
	Timestamp     time.Time `json:"timestamp"`
	CPUPercent    float64   `json:"cpuPercent"`
	MemoryUsedMb  float64   `json:"memoryUsedMb"`
	MemoryLimitMb int       `json:"memoryLimitMb"`
	OnlinePlayers int       `json:"onlinePlayers"`
	TPS           float64   `json:"tps"`
}

// OnlinePlayer represents an active player connected to a server.
type OnlinePlayer struct {
	Name     string    `json:"name"`
	UUID     string    `json:"uuid"`
	JoinedAt time.Time `json:"joinedAt"`
	PingMs   int       `json:"pingMs"`
	IsOp     bool      `json:"isOp"`
}

// ConsoleLogEntry represents a single console log line.
type ConsoleLogEntry struct {
	ID        string    `json:"id"`
	Timestamp time.Time `json:"timestamp"`
	Level     string    `json:"level"`
	Message   string    `json:"message"`
}

// BackupRecord tracks a tar.gz backup archive on disk.
type BackupRecord struct {
	ID        string    `json:"id"`
	ServerID  string    `json:"serverId"`
	Label     string    `json:"label"`
	SizeBytes int64     `json:"sizeBytes"`
	CreatedAt time.Time `json:"createdAt"`
	FilePath  string    `json:"filePath"`
}

// ServerWorld describes a Minecraft Java or Bedrock world directory inside a server.
type ServerWorld struct {
	ID         string    `json:"id"`
	Name       string    `json:"name"`
	Edition    string    `json:"edition"` // "java" | "bedrock"
	Path       string    `json:"path"`
	Active     bool      `json:"active"`
	SizeBytes  int64     `json:"sizeBytes"`
	Seed       string    `json:"seed"`
	LevelType  string    `json:"levelType"`
	GameMode   string    `json:"gameMode"`
	Difficulty string    `json:"difficulty"`
	UpdatedAt  time.Time `json:"updatedAt"`
}

// ServerContentItem describes an installed MOD, resource pack, data pack, or Bedrock BP/RP.
type ServerContentItem struct {
	ID          string    `json:"id"`
	Category    string    `json:"category"` // "mods" | "resourcepacks" | "datapacks" | "behavior_packs" | "resource_packs"
	Name        string    `json:"name"`
	FileName    string    `json:"fileName"`
	SizeBytes   int64     `json:"sizeBytes"`
	Enabled     bool      `json:"enabled"`
	PackUUID    string    `json:"packUuid"`
	PackVersion string    `json:"packVersion"`
	Description string    `json:"description"`
	UpdatedAt   time.Time `json:"updatedAt"`
}

// RoomPlayer represents a connected participant in a built-in LAN room.
type RoomPlayer struct {
	ID       string    `json:"id"`
	Name     string    `json:"name"`
	IsHost   bool      `json:"isHost"`
	IsReady  bool      `json:"isReady"`
	JoinedAt time.Time `json:"joinedAt"`
}

// RoomMessage represents a chat/system/event message in a LAN room.
type RoomMessage struct {
	ID        string    `json:"id"`
	Sender    string    `json:"sender"`
	Text      string    `json:"text"`
	Timestamp time.Time `json:"timestamp"`
	Type      string    `json:"type"` // "chat" | "system" | "event"
}

// RoomStateResponse is returned by GET /api/v1/rooms/{serverId}.
type RoomStateResponse struct {
	RoomCode    string        `json:"roomCode"`
	ServerName  string        `json:"serverName"`
	HostAddress string        `json:"hostAddress"`
	Players     []RoomPlayer  `json:"players"`
	State       string        `json:"state"`
	Messages    []RoomMessage `json:"messages"`
}

// ConsoleEvent is broadcast over WS /api/v1/servers/{id}/console.
type ConsoleEvent struct {
	Type    string           `json:"type"` // "log" | "metrics" | "status"
	Entry   *ConsoleLogEntry `json:"entry,omitempty"`
	Data    *MetricsPoint    `json:"data,omitempty"`
	Players []OnlinePlayer   `json:"players,omitempty"`
	Status  string           `json:"status,omitempty"`
}

// CloudVpsRegion describes an available dedicated VPS region for Method A brokerage.
type CloudVpsRegion struct {
	Code     string `json:"code"`
	Name     string `json:"name"`
	Country  string `json:"country"`
	PingHint string `json:"pingHint"`
}

// CloudVpsPlan describes a 1-to-1 dedicated VPS plan offered by GameForge (Method A).
type CloudVpsPlan struct {
	ID                 string  `json:"id"`
	Name               string  `json:"name"`
	Provider           string  `json:"provider"`
	ProviderPlanCode   string  `json:"providerPlanCode"`
	VCPU               int     `json:"vcpu"`
	MemoryGb           int     `json:"memoryGb"`
	StorageGb          int     `json:"storageGb"`
	BandwidthTb        int     `json:"bandwidthTb"`
	RecommendedPlayers string  `json:"recommendedPlayers"`
	WholesaleUsd       float64 `json:"wholesaleUsd"`
	RetailJpy          int     `json:"retailJpy"`
	MarginJpy          int     `json:"marginJpy"`
	MarginPercent      float64 `json:"marginPercent"`
	RecommendedFor     string  `json:"recommendedFor"`
}

// CloudVpsInstance represents a provisioned dedicated VPS instance linked to a GameForge host and server.
type CloudVpsInstance struct {
	ID               string    `json:"id"`
	UserID           string    `json:"userId"`
	Name             string    `json:"name"`
	Provider         string    `json:"provider"`
	ProviderMode     string    `json:"providerMode"` // "live" | "simulated"
	ExternalID       string    `json:"externalId"`
	PlanID           string    `json:"planId"`
	PlanName         string    `json:"planName"`
	Region           string    `json:"region"`
	RegionName       string    `json:"regionName"`
	TemplateID       string    `json:"templateId"`
	TemplateName     string    `json:"templateName"`
	Status           string    `json:"status"` // "provisioning" | "active" | "stopped" | "suspended" | "terminated"
	IPv4             string    `json:"ipv4"`
	Hostname         string    `json:"hostname"`
	GamePort         int       `json:"gamePort"`
	ConnectAddress   string    `json:"connectAddress"`
	HostNodeID       string    `json:"hostNodeId"`
	ServerID         string    `json:"serverId"`
	VCPU             int       `json:"vcpu"`
	MemoryGb         int       `json:"memoryGb"`
	StorageGb        int       `json:"storageGb"`
	WholesaleUsd     float64   `json:"wholesaleUsd"`
	RetailJpy        int       `json:"retailJpy"`
	MarginJpy        int       `json:"marginJpy"`
	BillingChannel   string    `json:"billingChannel"` // "stripe_web" | "apple_iap" | "google_play"
	BillingStatus    string    `json:"billingStatus"`  // "active" | "past_due" | "canceled"
	NextBillingAt    time.Time `json:"nextBillingAt"`
	SshDisabled      bool      `json:"sshDisabled"`
	CloudInitPreview string    `json:"cloudInitPreview"`
	CreatedAt        time.Time `json:"createdAt"`
	UpdatedAt        time.Time `json:"updatedAt"`
}

// CloneServerConfig returns a deep copy with non-nil slices and maps.
func CloneServerConfig(cfg ServerConfig) ServerConfig {
	out := cfg
	out.Properties = make(map[string]string, len(cfg.Properties))
	for k, v := range cfg.Properties {
		out.Properties[k] = v
	}
	out.EnvVars = make(map[string]string, len(cfg.EnvVars))
	for k, v := range cfg.EnvVars {
		out.EnvVars[k] = v
	}
	out.VolumeMounts = make([]string, len(cfg.VolumeMounts))
	copy(out.VolumeMounts, cfg.VolumeMounts)
	out.Whitelist = make([]string, len(cfg.Whitelist))
	copy(out.Whitelist, cfg.Whitelist)
	return out
}

// CloneServer returns a deep copy of a GameServer.
func CloneServer(s GameServer) GameServer {
	s.Config = CloneServerConfig(s.Config)
	return s
}

// CloneHost returns a deep copy of a HostNode with a non-nil Tags slice.
func CloneHost(h HostNode) HostNode {
	tags := make([]string, len(h.Tags))
	copy(tags, h.Tags)
	h.Tags = tags
	return h
}

// DefaultAutoSleep returns sensible default AutoSleepConfig values.
func DefaultAutoSleep() AutoSleepConfig {
	return AutoSleepConfig{
		Enabled:         false,
		IdleMinutes:     15,
		ScheduleEnabled: false,
		SleepStartHour:  2,
		SleepEndHour:    7,
	}
}
