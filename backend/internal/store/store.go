package store

import (
	"encoding/json"
	"errors"
	"fmt"
	"os"
	"path/filepath"
	"sort"
	"strings"
	"sync"
	"time"

	"github.com/google/uuid"
	"golang.org/x/crypto/bcrypt"

	"github.com/koan0717/ios-game-server-app/backend/internal/models"
	"github.com/koan0717/ios-game-server-app/backend/internal/templates"
)

const (
	LocalHostID = "host_local"
	DemoEmail   = "demo@gameforge.app"
	DemoPass    = "demo1234"
	DemoName    = "Demo Admin"
)

var (
	ErrNotFound      = errors.New("not found")
	ErrAlreadyExists = errors.New("already exists")
	ErrProtectedHost = errors.New("local host cannot be deleted")
)

type persistedState struct {
	Users          map[string]models.User             `json:"-"`
	Hosts          map[string]models.HostNode         `json:"hosts"`
	Servers        map[string]models.GameServer       `json:"servers"`
	Backups        map[string][]models.BackupRecord   `json:"backups"`
	CloudInstances map[string]models.CloudVpsInstance `json:"cloudInstances"`
}

// diskUser is the on-disk form of a user. models.User hides PasswordHash from
// API responses (json:"-"), so the hash is persisted through this separate type.
type diskUser struct {
	ID           string    `json:"id"`
	Email        string    `json:"email"`
	DisplayName  string    `json:"displayName"`
	PasswordHash string    `json:"passwordHash"`
	CreatedAt    time.Time `json:"createdAt"`
}

// diskState is the full state.json layout.
type diskState struct {
	Users          map[string]diskUser                `json:"users"`
	Hosts          map[string]models.HostNode         `json:"hosts"`
	Servers        map[string]models.GameServer       `json:"servers"`
	Backups        map[string][]models.BackupRecord   `json:"backups"`
	CloudInstances map[string]models.CloudVpsInstance `json:"cloudInstances"`
}

func toDiskUsers(in map[string]models.User) map[string]diskUser {
	out := make(map[string]diskUser, len(in))
	for id, u := range in {
		out[id] = diskUser{
			ID:           u.ID,
			Email:        u.Email,
			DisplayName:  u.DisplayName,
			PasswordHash: u.PasswordHash,
			CreatedAt:    u.CreatedAt,
		}
	}
	return out
}

func fromDiskUsers(in map[string]diskUser) map[string]models.User {
	out := make(map[string]models.User, len(in))
	for id, d := range in {
		out[id] = models.User{
			ID:           d.ID,
			Email:        d.Email,
			DisplayName:  d.DisplayName,
			PasswordHash: d.PasswordHash,
			CreatedAt:    d.CreatedAt,
		}
	}
	return out
}

// Store is a thread-safe JSON-backed repository persisted atomically via tmp+rename.
type Store struct {
	mu       sync.RWMutex
	filePath string
	state    persistedState
}

// Options configures initial store seeding.
type Options struct {
	DataDir           string
	Port              string
	PublicHost        string
	DockerAvailable   bool
	RuntimeMode       string
	SeedSampleServers bool
}

// Open loads or initializes DATA_DIR/state.json and ensures the demo user and local host exist.
func Open(opts Options) (*Store, error) {
	if err := os.MkdirAll(opts.DataDir, 0o755); err != nil {
		return nil, fmt.Errorf("mkdir data dir: %w", err)
	}
	s := &Store{
		filePath: filepath.Join(opts.DataDir, "state.json"),
		state: persistedState{
			Users:          make(map[string]models.User),
			Hosts:          make(map[string]models.HostNode),
			Servers:        make(map[string]models.GameServer),
			Backups:        make(map[string][]models.BackupRecord),
			CloudInstances: make(map[string]models.CloudVpsInstance),
		},
	}

	if raw, err := os.ReadFile(s.filePath); err == nil && len(raw) > 0 {
		var d diskState
		if err := json.Unmarshal(raw, &d); err != nil {
			return nil, fmt.Errorf("decode %s: %w", s.filePath, err)
		}
		s.state.Users = fromDiskUsers(d.Users)
		s.state.Hosts = d.Hosts
		s.state.Servers = d.Servers
		s.state.Backups = d.Backups
		s.state.CloudInstances = d.CloudInstances
		if s.state.Users == nil {
			s.state.Users = make(map[string]models.User)
		}
		if s.state.Hosts == nil {
			s.state.Hosts = make(map[string]models.HostNode)
		}
		if s.state.Servers == nil {
			s.state.Servers = make(map[string]models.GameServer)
		}
		if s.state.Backups == nil {
			s.state.Backups = make(map[string][]models.BackupRecord)
		}
		if s.state.CloudInstances == nil {
			s.state.CloudInstances = make(map[string]models.CloudVpsInstance)
		}
	} else if err != nil && !os.IsNotExist(err) {
		return nil, fmt.Errorf("read %s: %w", s.filePath, err)
	}

	changed := false
	// Ensure demo user exists with a usable password hash. A demo user loaded from
	// a state.json written before password hashes were persisted has an empty hash
	// and is repaired here.
	if u, exists := s.findUserByEmailLocked(DemoEmail); !exists {
		hash, err := bcrypt.GenerateFromPassword([]byte(DemoPass), bcrypt.DefaultCost)
		if err != nil {
			return nil, fmt.Errorf("hash demo password: %w", err)
		}
		id := "usr_demo"
		s.state.Users[id] = models.User{
			ID:           id,
			Email:        DemoEmail,
			DisplayName:  DemoName,
			PasswordHash: string(hash),
			CreatedAt:    time.Now().UTC(),
		}
		changed = true
	} else if u.PasswordHash == "" {
		hash, err := bcrypt.GenerateFromPassword([]byte(DemoPass), bcrypt.DefaultCost)
		if err != nil {
			return nil, fmt.Errorf("hash demo password: %w", err)
		}
		u.PasswordHash = string(hash)
		s.state.Users[u.ID] = u
		changed = true
	}

	// Ensure default local host exists and reflects live runtime status
	localBase := fmt.Sprintf("http://%s:%s", opts.PublicHost, opts.Port)
	if h, ok := s.state.Hosts[LocalHostID]; !ok {
		s.state.Hosts[LocalHostID] = models.HostNode{
			ID:              LocalHostID,
			Name:            "Local Host",
			BaseURL:         localBase,
			APIKey:          "",
			Region:          "local",
			Tags:            []string{"local", opts.RuntimeMode},
			IsLocal:         true,
			Status:          models.HostStatusOnline,
			LatencyMs:       1,
			DockerAvailable: opts.DockerAvailable,
			CreatedAt:       time.Now().UTC(),
		}
		changed = true
	} else {
		h.IsLocal = true
		h.Status = models.HostStatusOnline
		h.DockerAvailable = opts.DockerAvailable
		if h.BaseURL == "" {
			h.BaseURL = localBase
		}
		if h.Tags == nil {
			h.Tags = []string{"local"}
		}
		s.state.Hosts[LocalHostID] = h
		changed = true
	}

	// Optional sample servers only when SEED_SAMPLE_SERVERS=true and store has no servers
	if opts.SeedSampleServers && len(s.state.Servers) == 0 {
		s.seedSampleServersLocked(opts.PublicHost, opts.Port, opts.RuntimeMode)
		changed = true
	}

	if changed {
		if err := s.persistLocked(); err != nil {
			return nil, err
		}
	}
	return s, nil
}

func (s *Store) seedSampleServersLocked(publicHost, port, runtimeMode string) {
	now := time.Now().UTC()
	addSample := func(name, templateID string, srvPort int, mem int, cpu float64, maxPlayers int, status string, autoSleep models.AutoSleepConfig) {
		tpl, ok := templates.Find(templateID)
		if !ok {
			return
		}
		id := "srv_" + uuid.NewString()[:8]
		rt := runtimeMode
		if templateID == "lan-room" {
			rt = models.RuntimeRoom
		}
		addr := fmt.Sprintf("%s:%d", publicHost, srvPort)
		if templateID == "lan-room" {
			addr = fmt.Sprintf("ws://%s:%s/api/v1/rooms/%s/ws", publicHost, port, id)
		}
		s.state.Servers[id] = models.GameServer{
			ID:             id,
			Name:           name,
			TemplateID:     tpl.ID,
			TemplateName:   tpl.Name,
			Category:       tpl.Category,
			HostID:         LocalHostID,
			Status:         status,
			RuntimeType:    rt,
			ConnectAddress: addr,
			Port:           srvPort,
			Protocol:       tpl.Protocol,
			DockerImage:    tpl.DockerImage,
			DockerTag:      tpl.DefaultTag,
			MaxPlayers:     maxPlayers,
			MemoryLimitMb:  mem,
			CPULimitCores:  cpu,
			Config: models.ServerConfig{
				Properties:       tpl.DefaultProperties,
				EnvVars:          tpl.DefaultEnv,
				VolumeMounts:     []string{},
				StartupCommand:   "",
				WhitelistEnabled: false,
				Whitelist:        []string{},
				AutoSleep:        autoSleep,
			},
			LastActivityAt: now,
			CreatedAt:      now,
			UpdatedAt:      now,
		}
	}

	addSample("Survival SMP", "minecraft-java", 25565, 4096, 2.0, 20, models.StatusStopped, models.AutoSleepConfig{
		Enabled: true, IdleMinutes: 15, ScheduleEnabled: false, SleepStartHour: 2, SleepEndHour: 7,
	})
	addSample("Palworld Friends", "palworld", 8211, 8192, 4.0, 16, models.StatusSleeping, models.AutoSleepConfig{
		Enabled: true, IdleMinutes: 20, ScheduleEnabled: true, SleepStartHour: 2, SleepEndHour: 8,
	})
	addSample("Factory MegaBase", "factorio", 34197, 2048, 2.0, 12, models.StatusStopped, models.DefaultAutoSleep())
}

// Users

func (s *Store) findUserByEmailLocked(email string) (models.User, bool) {
	norm := strings.ToLower(strings.TrimSpace(email))
	for _, u := range s.state.Users {
		if strings.ToLower(u.Email) == norm {
			return u, true
		}
	}
	return models.User{}, false
}

func (s *Store) CreateUser(u models.User) (models.User, error) {
	s.mu.Lock()
	defer s.mu.Unlock()
	if _, exists := s.findUserByEmailLocked(u.Email); exists {
		return models.User{}, ErrAlreadyExists
	}
	u.Email = strings.ToLower(strings.TrimSpace(u.Email))
	if u.ID == "" {
		u.ID = "usr_" + uuid.NewString()[:8]
	}
	if u.CreatedAt.IsZero() {
		u.CreatedAt = time.Now().UTC()
	}
	s.state.Users[u.ID] = u
	if err := s.persistLocked(); err != nil {
		delete(s.state.Users, u.ID)
		return models.User{}, err
	}
	return u, nil
}

func (s *Store) GetUserByEmail(email string) (models.User, error) {
	s.mu.RLock()
	defer s.mu.RUnlock()
	u, ok := s.findUserByEmailLocked(email)
	if !ok {
		return models.User{}, ErrNotFound
	}
	return u, nil
}

func (s *Store) GetUserByID(id string) (models.User, error) {
	s.mu.RLock()
	defer s.mu.RUnlock()
	u, ok := s.state.Users[id]
	if !ok {
		return models.User{}, ErrNotFound
	}
	return u, nil
}

// Hosts

func (s *Store) ListHosts() []models.HostNode {
	s.mu.RLock()
	defer s.mu.RUnlock()
	out := make([]models.HostNode, 0, len(s.state.Hosts))
	for _, h := range s.state.Hosts {
		out = append(out, models.CloneHost(h))
	}
	sort.Slice(out, func(i, j int) bool {
		if out[i].IsLocal != out[j].IsLocal {
			return out[i].IsLocal
		}
		return out[i].CreatedAt.Before(out[j].CreatedAt)
	})
	return out
}

func (s *Store) GetHost(id string) (models.HostNode, error) {
	s.mu.RLock()
	defer s.mu.RUnlock()
	h, ok := s.state.Hosts[id]
	if !ok {
		return models.HostNode{}, ErrNotFound
	}
	return models.CloneHost(h), nil
}

func (s *Store) CreateHost(h models.HostNode) (models.HostNode, error) {
	s.mu.Lock()
	defer s.mu.Unlock()
	if h.ID == "" {
		h.ID = "host_" + uuid.NewString()[:8]
	}
	if h.Status == "" {
		h.Status = models.HostStatusUnknown
	}
	if h.Tags == nil {
		h.Tags = []string{}
	}
	if h.CreatedAt.IsZero() {
		h.CreatedAt = time.Now().UTC()
	}
	s.state.Hosts[h.ID] = models.CloneHost(h)
	if err := s.persistLocked(); err != nil {
		delete(s.state.Hosts, h.ID)
		return models.HostNode{}, err
	}
	return models.CloneHost(h), nil
}

func (s *Store) UpdateHost(h models.HostNode) (models.HostNode, error) {
	s.mu.Lock()
	defer s.mu.Unlock()
	prev, ok := s.state.Hosts[h.ID]
	if !ok {
		return models.HostNode{}, ErrNotFound
	}
	h.IsLocal = prev.IsLocal
	h.CreatedAt = prev.CreatedAt
	if h.Tags == nil {
		h.Tags = []string{}
	}
	s.state.Hosts[h.ID] = models.CloneHost(h)
	if err := s.persistLocked(); err != nil {
		s.state.Hosts[h.ID] = prev
		return models.HostNode{}, err
	}
	return models.CloneHost(h), nil
}

func (s *Store) DeleteHost(id string) error {
	s.mu.Lock()
	defer s.mu.Unlock()
	h, ok := s.state.Hosts[id]
	if !ok {
		return ErrNotFound
	}
	if h.IsLocal {
		return ErrProtectedHost
	}
	delete(s.state.Hosts, id)
	if err := s.persistLocked(); err != nil {
		s.state.Hosts[id] = h
		return err
	}
	return nil
}

// Servers

func (s *Store) ListServers(hostID, status, templateID string) []models.GameServer {
	s.mu.RLock()
	defer s.mu.RUnlock()
	out := make([]models.GameServer, 0, len(s.state.Servers))
	for _, srv := range s.state.Servers {
		if hostID != "" && srv.HostID != hostID {
			continue
		}
		if status != "" && srv.Status != status {
			continue
		}
		if templateID != "" && srv.TemplateID != templateID {
			continue
		}
		out = append(out, models.CloneServer(srv))
	}
	sort.Slice(out, func(i, j int) bool {
		return out[i].CreatedAt.Before(out[j].CreatedAt)
	})
	return out
}

func (s *Store) CountActiveServers() int {
	s.mu.RLock()
	defer s.mu.RUnlock()
	n := 0
	for _, srv := range s.state.Servers {
		if srv.Status == models.StatusRunning || srv.Status == models.StatusStarting {
			n++
		}
	}
	return n
}

func (s *Store) GetServer(id string) (models.GameServer, error) {
	s.mu.RLock()
	defer s.mu.RUnlock()
	srv, ok := s.state.Servers[id]
	if !ok {
		return models.GameServer{}, ErrNotFound
	}
	return models.CloneServer(srv), nil
}

func (s *Store) CreateServer(srv models.GameServer) (models.GameServer, error) {
	s.mu.Lock()
	defer s.mu.Unlock()
	now := time.Now().UTC()
	if srv.ID == "" {
		srv.ID = "srv_" + uuid.NewString()[:8]
	}
	if srv.CreatedAt.IsZero() {
		srv.CreatedAt = now
	}
	srv.UpdatedAt = now
	if srv.LastActivityAt.IsZero() {
		srv.LastActivityAt = now
	}
	srv.Config = models.CloneServerConfig(srv.Config)
	s.state.Servers[srv.ID] = models.CloneServer(srv)
	if err := s.persistLocked(); err != nil {
		delete(s.state.Servers, srv.ID)
		return models.GameServer{}, err
	}
	return models.CloneServer(srv), nil
}

// UpdateServer atomically applies fn to the stored server and persists the result.
func (s *Store) UpdateServer(id string, fn func(*models.GameServer)) (models.GameServer, error) {
	s.mu.Lock()
	defer s.mu.Unlock()
	prev, ok := s.state.Servers[id]
	if !ok {
		return models.GameServer{}, ErrNotFound
	}
	updated := models.CloneServer(prev)
	fn(&updated)
	updated.Config = models.CloneServerConfig(updated.Config)
	updated.UpdatedAt = time.Now().UTC()
	s.state.Servers[id] = updated
	if err := s.persistLocked(); err != nil {
		s.state.Servers[id] = prev
		return models.GameServer{}, err
	}
	return models.CloneServer(updated), nil
}

// UpdateServerRuntimeFields updates volatile runtime metrics/counts in memory without forcing disk thrashing.
func (s *Store) UpdateServerRuntimeFields(id string, fn func(*models.GameServer)) (models.GameServer, error) {
	s.mu.Lock()
	defer s.mu.Unlock()
	srv, ok := s.state.Servers[id]
	if !ok {
		return models.GameServer{}, ErrNotFound
	}
	updated := models.CloneServer(srv)
	fn(&updated)
	updated.Config = models.CloneServerConfig(updated.Config)
	s.state.Servers[id] = updated
	return models.CloneServer(updated), nil
}

func (s *Store) DeleteServer(id string) error {
	s.mu.Lock()
	defer s.mu.Unlock()
	prev, ok := s.state.Servers[id]
	if !ok {
		return ErrNotFound
	}
	prevBackups := s.state.Backups[id]
	delete(s.state.Servers, id)
	delete(s.state.Backups, id)
	if err := s.persistLocked(); err != nil {
		s.state.Servers[id] = prev
		if prevBackups != nil {
			s.state.Backups[id] = prevBackups
		}
		return err
	}
	return nil
}

// Backups

func (s *Store) ListBackups(serverID string) []models.BackupRecord {
	s.mu.RLock()
	defer s.mu.RUnlock()
	src := s.state.Backups[serverID]
	out := make([]models.BackupRecord, len(src))
	copy(out, src)
	sort.Slice(out, func(i, j int) bool {
		return out[i].CreatedAt.After(out[j].CreatedAt)
	})
	return out
}

func (s *Store) GetBackup(serverID, backupID string) (models.BackupRecord, error) {
	s.mu.RLock()
	defer s.mu.RUnlock()
	for _, b := range s.state.Backups[serverID] {
		if b.ID == backupID {
			return b, nil
		}
	}
	return models.BackupRecord{}, ErrNotFound
}

func (s *Store) AddBackup(b models.BackupRecord) error {
	s.mu.Lock()
	defer s.mu.Unlock()
	if _, ok := s.state.Servers[b.ServerID]; !ok {
		return ErrNotFound
	}
	s.state.Backups[b.ServerID] = append(s.state.Backups[b.ServerID], b)
	if err := s.persistLocked(); err != nil {
		list := s.state.Backups[b.ServerID]
		s.state.Backups[b.ServerID] = list[:len(list)-1]
		return err
	}
	return nil
}

func (s *Store) DeleteBackup(serverID, backupID string) (models.BackupRecord, error) {
	s.mu.Lock()
	defer s.mu.Unlock()
	list := s.state.Backups[serverID]
	idx := -1
	var removed models.BackupRecord
	for i, b := range list {
		if b.ID == backupID {
			idx = i
			removed = b
			break
		}
	}
	if idx == -1 {
		return models.BackupRecord{}, ErrNotFound
	}
	updated := make([]models.BackupRecord, 0, len(list)-1)
	updated = append(updated, list[:idx]...)
	updated = append(updated, list[idx+1:]...)
	prev := list
	s.state.Backups[serverID] = updated
	if err := s.persistLocked(); err != nil {
		s.state.Backups[serverID] = prev
		return models.BackupRecord{}, err
	}
	return removed, nil
}

// Cloud VPS Instances (Method A dedicated VPS brokerage)

func (s *Store) ListCloudInstances(userID string) []models.CloudVpsInstance {
	s.mu.RLock()
	defer s.mu.RUnlock()
	out := make([]models.CloudVpsInstance, 0, len(s.state.CloudInstances))
	for _, inst := range s.state.CloudInstances {
		if userID != "" && inst.UserID != userID {
			continue
		}
		out = append(out, inst)
	}
	sort.Slice(out, func(i, j int) bool {
		return out[i].CreatedAt.After(out[j].CreatedAt)
	})
	return out
}

func (s *Store) GetCloudInstance(id string) (models.CloudVpsInstance, error) {
	s.mu.RLock()
	defer s.mu.RUnlock()
	inst, ok := s.state.CloudInstances[id]
	if !ok {
		return models.CloudVpsInstance{}, ErrNotFound
	}
	return inst, nil
}

func (s *Store) CreateCloudInstance(inst models.CloudVpsInstance) (models.CloudVpsInstance, error) {
	s.mu.Lock()
	defer s.mu.Unlock()
	if inst.ID == "" {
		inst.ID = "vps_" + uuid.NewString()[:8]
	}
	now := time.Now().UTC()
	if inst.CreatedAt.IsZero() {
		inst.CreatedAt = now
	}
	inst.UpdatedAt = now
	s.state.CloudInstances[inst.ID] = inst
	if err := s.persistLocked(); err != nil {
		delete(s.state.CloudInstances, inst.ID)
		return models.CloudVpsInstance{}, err
	}
	return inst, nil
}

func (s *Store) UpdateCloudInstance(id string, fn func(*models.CloudVpsInstance)) (models.CloudVpsInstance, error) {
	s.mu.Lock()
	defer s.mu.Unlock()
	inst, ok := s.state.CloudInstances[id]
	if !ok {
		return models.CloudVpsInstance{}, ErrNotFound
	}
	prev := inst
	fn(&inst)
	inst.UpdatedAt = time.Now().UTC()
	s.state.CloudInstances[id] = inst
	if err := s.persistLocked(); err != nil {
		s.state.CloudInstances[id] = prev
		return models.CloudVpsInstance{}, err
	}
	return inst, nil
}

func (s *Store) DeleteCloudInstance(id string) error {
	s.mu.Lock()
	defer s.mu.Unlock()
	prev, ok := s.state.CloudInstances[id]
	if !ok {
		return ErrNotFound
	}
	delete(s.state.CloudInstances, id)
	if err := s.persistLocked(); err != nil {
		s.state.CloudInstances[id] = prev
		return err
	}
	return nil
}

func (s *Store) persistLocked() error {
	data, err := json.MarshalIndent(diskState{
		Users:          toDiskUsers(s.state.Users),
		Hosts:          s.state.Hosts,
		Servers:        s.state.Servers,
		Backups:        s.state.Backups,
		CloudInstances: s.state.CloudInstances,
	}, "", "  ")
	if err != nil {
		return fmt.Errorf("marshal state: %w", err)
	}
	tmpPath := s.filePath + ".tmp"
	if err := os.WriteFile(tmpPath, data, 0o600); err != nil {
		return fmt.Errorf("write temp state: %w", err)
	}
	if err := os.Rename(tmpPath, s.filePath); err != nil {
		_ = os.Remove(tmpPath)
		return fmt.Errorf("rename temp state: %w", err)
	}
	return nil
}
