package runtime

import (
	"bufio"
	"bytes"
	"context"
	"encoding/binary"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"net"
	"net/http"
	"net/url"
	"path/filepath"
	"strconv"
	"strings"
	"sync"
	"time"

	"github.com/google/uuid"

	"github.com/koan0717/ios-game-server-app/backend/internal/models"
)

const dockerBaseURL = "http://docker"

// DockerInfo summarizes Docker daemon /info metadata.
type DockerInfo struct {
	MemTotal        int64  `json:"MemTotal"`
	NCPU            int    `json:"NCPU"`
	Name            string `json:"Name"`
	OperatingSystem string `json:"OperatingSystem"`
	Architecture    string `json:"Architecture"`
}

// DockerRuntime manages game server containers directly over the Docker Unix socket
// using unversioned HTTP API paths (compatible with modern Docker Engine API 1.57+).
type DockerRuntime struct {
	sockPath   string
	dataDir    string
	httpClient *http.Client

	mu       sync.RWMutex
	subs     map[string]map[chan models.ConsoleLogEntry]struct{}
	localLog map[string][]models.ConsoleLogEntry
}

// NewDockerRuntime constructs a DockerRuntime dialing sockPath.
func NewDockerRuntime(sockPath, dataDir string) *DockerRuntime {
	dialer := &net.Dialer{Timeout: 5 * time.Second}
	tr := &http.Transport{
		DialContext: func(ctx context.Context, _, _ string) (net.Conn, error) {
			return dialer.DialContext(ctx, "unix", sockPath)
		},
	}
	return &DockerRuntime{
		sockPath: sockPath,
		dataDir:  dataDir,
		httpClient: &http.Client{
			Transport: tr,
			Timeout:   30 * time.Second,
		},
		subs:     make(map[string]map[chan models.ConsoleLogEntry]struct{}),
		localLog: make(map[string][]models.ConsoleLogEntry),
	}
}

func (d *DockerRuntime) Mode() string { return models.RuntimeDocker }

// Ping verifies the Docker daemon responds "OK" on GET /_ping.
func (d *DockerRuntime) Ping(ctx context.Context) error {
	ctx, cancel := context.WithTimeout(ctx, 2*time.Second)
	defer cancel()
	req, err := http.NewRequestWithContext(ctx, http.MethodGet, dockerBaseURL+"/_ping", nil)
	if err != nil {
		return err
	}
	resp, err := d.httpClient.Do(req)
	if err != nil {
		return err
	}
	defer resp.Body.Close()
	if resp.StatusCode != http.StatusOK {
		return fmt.Errorf("docker ping returned HTTP %d", resp.StatusCode)
	}
	return nil
}

// Info queries unversioned GET /info from the Docker daemon.
func (d *DockerRuntime) Info(ctx context.Context) (DockerInfo, error) {
	ctx, cancel := context.WithTimeout(ctx, 3*time.Second)
	defer cancel()
	req, err := http.NewRequestWithContext(ctx, http.MethodGet, dockerBaseURL+"/info", nil)
	if err != nil {
		return DockerInfo{}, err
	}
	resp, err := d.httpClient.Do(req)
	if err != nil {
		return DockerInfo{}, err
	}
	defer resp.Body.Close()
	if resp.StatusCode != http.StatusOK {
		return DockerInfo{}, readDockerError(resp)
	}
	var info DockerInfo
	if err := json.NewDecoder(resp.Body).Decode(&info); err != nil {
		return DockerInfo{}, err
	}
	return info, nil
}

func (d *DockerRuntime) doJSON(ctx context.Context, method, path string, body any) (*http.Response, error) {
	var r io.Reader
	if body != nil {
		b, err := json.Marshal(body)
		if err != nil {
			return nil, err
		}
		r = bytes.NewReader(b)
	}
	req, err := http.NewRequestWithContext(ctx, method, dockerBaseURL+path, r)
	if err != nil {
		return nil, err
	}
	if body != nil {
		req.Header.Set("Content-Type", "application/json")
	}
	return d.httpClient.Do(req)
}

func (d *DockerRuntime) pullImage(ctx context.Context, image, tag string) error {
	if tag == "" {
		tag = "latest"
	}
	q := url.Values{}
	q.Set("fromImage", image)
	q.Set("tag", tag)
	pullClient := &http.Client{
		Transport: d.httpClient.Transport,
		Timeout:   10 * time.Minute,
	}
	req, err := http.NewRequestWithContext(ctx, http.MethodPost, dockerBaseURL+"/images/create?"+q.Encode(), nil)
	if err != nil {
		return err
	}
	resp, err := pullClient.Do(req)
	if err != nil {
		return err
	}
	defer resp.Body.Close()
	if resp.StatusCode >= 400 {
		return readDockerError(resp)
	}
	_, _ = io.Copy(io.Discard, resp.Body)
	return nil
}

func (d *DockerRuntime) Start(ctx context.Context, srv *models.GameServer) (string, error) {
	srvDir, err := serverDataDir(d.dataDir, srv.ID)
	if err != nil {
		return "", err
	}
	if err := ensureServerSeedFiles(srvDir, srv); err != nil {
		return "", err
	}

	// Reuse existing container if still present.
	if srv.ContainerID != "" {
		resp, err := d.doJSON(ctx, http.MethodGet, "/containers/"+url.PathEscape(srv.ContainerID)+"/json", nil)
		if err == nil {
			code := resp.StatusCode
			_ = resp.Body.Close()
			if code == http.StatusOK {
				startResp, err := d.doJSON(ctx, http.MethodPost, "/containers/"+url.PathEscape(srv.ContainerID)+"/start", nil)
				if err != nil {
					return srv.ContainerID, err
				}
				defer startResp.Body.Close()
				if startResp.StatusCode == http.StatusNoContent || startResp.StatusCode == http.StatusNotModified {
					d.recordLog(srv.ID, models.LogSystem, fmt.Sprintf("Started existing container %s", shortID(srv.ContainerID)))
					return srv.ContainerID, nil
				}
				return srv.ContainerID, readDockerError(startResp)
			}
		}
	}

	image := strings.TrimSpace(srv.DockerImage)
	if image == "" {
		return "", errors.New("docker image is required")
	}
	tag := strings.TrimSpace(srv.DockerTag)
	if tag == "" {
		tag = "latest"
	}
	fullImage := image
	if !strings.Contains(image, ":") {
		fullImage = image + ":" + tag
	}

	payload := d.buildCreatePayload(srv, srvDir, fullImage)
	containerName := "gameforge-" + srv.ID
	createPath := "/containers/create?name=" + url.QueryEscape(containerName)

	resp, err := d.doJSON(ctx, http.MethodPost, createPath, payload)
	if err != nil {
		return "", err
	}
	if resp.StatusCode == http.StatusNotFound {
		_ = resp.Body.Close()
		d.recordLog(srv.ID, models.LogSystem, fmt.Sprintf("Pulling image %s...", fullImage))
		if err := d.pullImage(ctx, image, tag); err != nil {
			return "", fmt.Errorf("pull image %s: %w", fullImage, err)
		}
		resp, err = d.doJSON(ctx, http.MethodPost, createPath, payload)
		if err != nil {
			return "", err
		}
	}
	defer resp.Body.Close()
	if resp.StatusCode != http.StatusCreated {
		return "", readDockerError(resp)
	}
	var created struct {
		ID string `json:"Id"`
	}
	if err := json.NewDecoder(resp.Body).Decode(&created); err != nil {
		return "", fmt.Errorf("decode create container response: %w", err)
	}

	startResp, err := d.doJSON(ctx, http.MethodPost, "/containers/"+url.PathEscape(created.ID)+"/start", nil)
	if err != nil {
		return created.ID, err
	}
	defer startResp.Body.Close()
	if startResp.StatusCode != http.StatusNoContent && startResp.StatusCode != http.StatusNotModified {
		return created.ID, readDockerError(startResp)
	}
	d.recordLog(srv.ID, models.LogSystem, fmt.Sprintf("Container %s (%s) started", shortID(created.ID), fullImage))
	return created.ID, nil
}

func (d *DockerRuntime) buildCreatePayload(srv *models.GameServer, srvDir, fullImage string) map[string]any {
	env := make([]string, 0, len(srv.Config.EnvVars))
	for k, v := range srv.Config.EnvVars {
		env = append(env, k+"="+v)
	}

	exposed := make(map[string]struct{})
	bindings := make(map[string][]map[string]string)
	addPort := func(proto string) {
		if srv.Port <= 0 {
			return
		}
		key := fmt.Sprintf("%d/%s", srv.Port, proto)
		exposed[key] = struct{}{}
		bindings[key] = []map[string]string{{"HostPort": strconv.Itoa(srv.Port)}}
	}
	switch strings.ToLower(srv.Protocol) {
	case "tcp":
		addPort("tcp")
	case "udp":
		addPort("udp")
	default:
		addPort("tcp")
		addPort("udp")
	}

	absDir, err := filepath.Abs(srvDir)
	if err != nil {
		absDir = srvDir
	}
	binds := []string{absDir + ":/data"}
	for _, m := range srv.Config.VolumeMounts {
		if trimmed := strings.TrimSpace(m); trimmed != "" {
			binds = append(binds, trimmed)
		}
	}

	hostConfig := map[string]any{
		"PortBindings": bindings,
		"Binds":        binds,
	}
	if srv.MemoryLimitMb > 0 {
		hostConfig["Memory"] = int64(srv.MemoryLimitMb) * 1024 * 1024
	}
	if srv.CPULimitCores > 0 {
		hostConfig["NanoCpus"] = int64(srv.CPULimitCores * 1e9)
	}

	payload := map[string]any{
		"Image":        fullImage,
		"Env":          env,
		"ExposedPorts": exposed,
		"HostConfig":   hostConfig,
		"Labels": map[string]string{
			"app.gameforge.serverId":   srv.ID,
			"app.gameforge.templateId": srv.TemplateID,
		},
	}
	if cmd := splitCommandLine(srv.Config.StartupCommand); len(cmd) > 0 {
		payload["Cmd"] = cmd
	}
	return payload
}

func (d *DockerRuntime) Stop(ctx context.Context, srv *models.GameServer) error {
	if srv.ContainerID == "" {
		return nil
	}
	resp, err := d.doJSON(ctx, http.MethodPost, "/containers/"+url.PathEscape(srv.ContainerID)+"/stop?t=10", nil)
	if err != nil {
		return err
	}
	defer resp.Body.Close()
	if resp.StatusCode == http.StatusNoContent || resp.StatusCode == http.StatusNotModified || resp.StatusCode == http.StatusNotFound {
		d.recordLog(srv.ID, models.LogSystem, fmt.Sprintf("Container %s stopped", shortID(srv.ContainerID)))
		return nil
	}
	return readDockerError(resp)
}

func (d *DockerRuntime) Restart(ctx context.Context, srv *models.GameServer) error {
	if srv.ContainerID == "" {
		cid, err := d.Start(ctx, srv)
		if err == nil {
			srv.ContainerID = cid
		}
		return err
	}
	resp, err := d.doJSON(ctx, http.MethodPost, "/containers/"+url.PathEscape(srv.ContainerID)+"/restart?t=10", nil)
	if err != nil {
		return err
	}
	defer resp.Body.Close()
	if resp.StatusCode == http.StatusNotFound {
		srv.ContainerID = ""
		cid, err := d.Start(ctx, srv)
		if err == nil {
			srv.ContainerID = cid
		}
		return err
	}
	if resp.StatusCode == http.StatusNoContent {
		d.recordLog(srv.ID, models.LogSystem, fmt.Sprintf("Container %s restarted", shortID(srv.ContainerID)))
		return nil
	}
	return readDockerError(resp)
}

func (d *DockerRuntime) Remove(ctx context.Context, srv *models.GameServer) error {
	if srv.ContainerID != "" {
		resp, err := d.doJSON(ctx, http.MethodDelete, "/containers/"+url.PathEscape(srv.ContainerID)+"?force=true", nil)
		if err != nil {
			return err
		}
		_ = resp.Body.Close()
	}
	d.mu.Lock()
	delete(d.localLog, srv.ID)
	d.mu.Unlock()
	removeServerDiskData(d.dataDir, srv.ID)
	return nil
}

func (d *DockerRuntime) SendCommand(ctx context.Context, srv *models.GameServer, command string) (string, error) {
	cmdStr := strings.TrimSpace(command)
	if cmdStr == "" {
		return "", errors.New("command cannot be empty")
	}
	d.recordLog(srv.ID, models.LogCmd, "> "+cmdStr)

	if srv.ContainerID == "" {
		return "", errors.New("server container is not running")
	}

	var execCmd []string
	if srv.TemplateID == "minecraft-java" || srv.TemplateID == "palworld" {
		execCmd = append([]string{"rcon-cli"}, strings.Fields(cmdStr)...)
	} else {
		execCmd = []string{"/bin/sh", "-c", cmdStr}
	}

	createResp, err := d.doJSON(ctx, http.MethodPost, "/containers/"+url.PathEscape(srv.ContainerID)+"/exec", map[string]any{
		"AttachStdout": true,
		"AttachStderr": true,
		"Cmd":          execCmd,
	})
	if err != nil {
		return "", err
	}
	defer createResp.Body.Close()
	if createResp.StatusCode != http.StatusCreated {
		return "", readDockerError(createResp)
	}
	var created struct {
		ID string `json:"Id"`
	}
	if err := json.NewDecoder(createResp.Body).Decode(&created); err != nil {
		return "", err
	}

	startResp, err := d.doJSON(ctx, http.MethodPost, "/exec/"+url.PathEscape(created.ID)+"/start", map[string]any{
		"Detach": false,
		"Tty":    false,
	})
	if err != nil {
		return "", err
	}
	defer startResp.Body.Close()
	raw, err := io.ReadAll(io.LimitReader(startResp.Body, 1<<20))
	if err != nil {
		return "", err
	}
	out := strings.TrimSpace(demuxDockerStream(raw))
	if out == "" {
		out = "Command executed"
	}
	d.recordLog(srv.ID, models.LogInfo, out)
	return out, nil
}

func (d *DockerRuntime) GetMetrics(ctx context.Context, srv *models.GameServer) (models.MetricsPoint, error) {
	point := models.MetricsPoint{
		Timestamp:     time.Now().UTC(),
		MemoryLimitMb: srv.MemoryLimitMb,
		TPS:           0,
	}
	if srv.ContainerID == "" || srv.Status != models.StatusRunning {
		return point, nil
	}

	resp, err := d.doJSON(ctx, http.MethodGet, "/containers/"+url.PathEscape(srv.ContainerID)+"/stats?stream=false", nil)
	if err != nil {
		return point, err
	}
	defer resp.Body.Close()
	if resp.StatusCode != http.StatusOK {
		return point, nil
	}

	var stats struct {
		CPUStats struct {
			CPUUsage struct {
				TotalUsage uint64 `json:"total_usage"`
			} `json:"cpu_usage"`
			SystemCPUUsage uint64 `json:"system_cpu_usage"`
			OnlineCPUs     int    `json:"online_cpus"`
		} `json:"cpu_stats"`
		PreCPUStats struct {
			CPUUsage struct {
				TotalUsage uint64 `json:"total_usage"`
			} `json:"cpu_usage"`
			SystemCPUUsage uint64 `json:"system_cpu_usage"`
		} `json:"precpu_stats"`
		MemoryStats struct {
			Usage uint64            `json:"usage"`
			Limit uint64            `json:"limit"`
			Stats map[string]uint64 `json:"stats"`
		} `json:"memory_stats"`
	}
	if err := json.NewDecoder(resp.Body).Decode(&stats); err != nil {
		return point, err
	}

	var cpuDelta, sysDelta float64
	if stats.CPUStats.CPUUsage.TotalUsage >= stats.PreCPUStats.CPUUsage.TotalUsage {
		cpuDelta = float64(stats.CPUStats.CPUUsage.TotalUsage - stats.PreCPUStats.CPUUsage.TotalUsage)
	}
	if stats.CPUStats.SystemCPUUsage >= stats.PreCPUStats.SystemCPUUsage {
		sysDelta = float64(stats.CPUStats.SystemCPUUsage - stats.PreCPUStats.SystemCPUUsage)
	}
	cpus := stats.CPUStats.OnlineCPUs
	if cpus <= 0 {
		cpus = 1
	}
	if sysDelta > 0 && cpuDelta > 0 {
		point.CPUPercent = round2((cpuDelta / sysDelta) * float64(cpus) * 100.0)
	}

	used := stats.MemoryStats.Usage
	if cache, ok := stats.MemoryStats.Stats["inactive_file"]; ok && used > cache {
		used -= cache
	} else if cache, ok := stats.MemoryStats.Stats["cache"]; ok && used > cache {
		used -= cache
	}
	point.MemoryUsedMb = round2(float64(used) / (1024 * 1024))
	if stats.MemoryStats.Limit > 0 && point.MemoryLimitMb == 0 {
		point.MemoryLimitMb = int(stats.MemoryStats.Limit / (1024 * 1024))
	}
	point.TPS = 20.0
	return point, nil
}

func (d *DockerRuntime) GetPlayers(_ context.Context, _ *models.GameServer) ([]models.OnlinePlayer, error) {
	return []models.OnlinePlayer{}, nil
}

func (d *DockerRuntime) GetLogs(ctx context.Context, srv *models.GameServer, tail int) ([]models.ConsoleLogEntry, error) {
	if tail <= 0 {
		tail = 100
	}
	entries := make([]models.ConsoleLogEntry, 0)
	if srv.ContainerID != "" {
		path := fmt.Sprintf("/containers/%s/logs?stdout=true&stderr=true&tail=%d", url.PathEscape(srv.ContainerID), tail)
		resp, err := d.doJSON(ctx, http.MethodGet, path, nil)
		if err == nil {
			defer resp.Body.Close()
			if resp.StatusCode == http.StatusOK {
				raw, _ := io.ReadAll(io.LimitReader(resp.Body, 2<<20))
				text := demuxDockerStream(raw)
				sc := bufio.NewScanner(strings.NewReader(text))
				for sc.Scan() {
					line := strings.TrimSpace(sc.Text())
					if line == "" {
						continue
					}
					entries = append(entries, models.ConsoleLogEntry{
						ID:        "log_" + uuid.NewString()[:8],
						Timestamp: time.Now().UTC(),
						Level:     inferLogLevel(line),
						Message:   line,
					})
				}
			}
		}
	}

	d.mu.RLock()
	cached := d.localLog[srv.ID]
	if len(cached) > 0 {
		entries = append(entries, cached...)
	}
	d.mu.RUnlock()

	if len(entries) > tail {
		entries = entries[len(entries)-tail:]
	}
	return entries, nil
}

func (d *DockerRuntime) SubscribeLogs(serverID string) (<-chan models.ConsoleLogEntry, func()) {
	ch := make(chan models.ConsoleLogEntry, 64)
	d.mu.Lock()
	if d.subs[serverID] == nil {
		d.subs[serverID] = make(map[chan models.ConsoleLogEntry]struct{})
	}
	d.subs[serverID][ch] = struct{}{}
	d.mu.Unlock()

	unsub := func() {
		d.mu.Lock()
		if m := d.subs[serverID]; m != nil {
			delete(m, ch)
			if len(m) == 0 {
				delete(d.subs, serverID)
			}
		}
		d.mu.Unlock()
	}
	return ch, unsub
}

func (d *DockerRuntime) CreateBackup(_ context.Context, srv *models.GameServer, label string) (models.BackupRecord, error) {
	rec, err := createTarGzBackup(d.dataDir, srv, label)
	if err != nil {
		return models.BackupRecord{}, err
	}
	d.recordLog(srv.ID, models.LogSystem, fmt.Sprintf("Created backup %s (%d bytes)", rec.ID, rec.SizeBytes))
	return rec, nil
}

func (d *DockerRuntime) RestoreBackup(_ context.Context, srv *models.GameServer, backup models.BackupRecord) error {
	if err := restoreTarGzBackup(d.dataDir, srv, backup); err != nil {
		return err
	}
	d.recordLog(srv.ID, models.LogSystem, fmt.Sprintf("Restored backup %s (%s)", backup.ID, backup.Label))
	return nil
}

func (d *DockerRuntime) recordLog(serverID, level, msg string) {
	entry := models.ConsoleLogEntry{
		ID:        "log_" + uuid.NewString()[:8],
		Timestamp: time.Now().UTC(),
		Level:     level,
		Message:   msg,
	}
	d.mu.Lock()
	buf := append(d.localLog[serverID], entry)
	if len(buf) > 500 {
		buf = buf[len(buf)-500:]
	}
	d.localLog[serverID] = buf
	subs := make([]chan models.ConsoleLogEntry, 0, len(d.subs[serverID]))
	for ch := range d.subs[serverID] {
		subs = append(subs, ch)
	}
	d.mu.Unlock()

	for _, ch := range subs {
		select {
		case ch <- entry:
		default:
		}
	}
}

func readDockerError(resp *http.Response) error {
	raw, _ := io.ReadAll(io.LimitReader(resp.Body, 8192))
	var payload struct {
		Message string `json:"message"`
	}
	if json.Unmarshal(raw, &payload) == nil && payload.Message != "" {
		return fmt.Errorf("docker API HTTP %d: %s", resp.StatusCode, payload.Message)
	}
	msg := strings.TrimSpace(string(raw))
	if msg == "" {
		return fmt.Errorf("docker API HTTP %d", resp.StatusCode)
	}
	return fmt.Errorf("docker API HTTP %d: %s", resp.StatusCode, msg)
}

func demuxDockerStream(data []byte) string {
	if len(data) < 8 {
		return string(data)
	}
	var out bytes.Buffer
	offset := 0
	for offset+8 <= len(data) {
		streamType := data[offset]
		if (streamType != 1 && streamType != 2 && streamType != 0) || data[offset+1] != 0 || data[offset+2] != 0 || data[offset+3] != 0 {
			// Not a multiplexed Docker header; return raw stream.
			if offset == 0 {
				return string(data)
			}
			out.Write(data[offset:])
			break
		}
		frameLen := int(binary.BigEndian.Uint32(data[offset+4 : offset+8]))
		offset += 8
		if frameLen < 0 || offset+frameLen > len(data) {
			out.Write(data[offset:])
			break
		}
		out.Write(data[offset : offset+frameLen])
		offset += frameLen
	}
	return out.String()
}

func inferLogLevel(line string) string {
	upper := strings.ToUpper(line)
	switch {
	case strings.Contains(upper, "ERROR") || strings.Contains(upper, "FATAL"):
		return models.LogError
	case strings.Contains(upper, "WARN"):
		return models.LogWarn
	default:
		return models.LogInfo
	}
}

func shortID(id string) string {
	if len(id) > 12 {
		return id[:12]
	}
	return id
}

func splitCommandLine(cmd string) []string {
	cmd = strings.TrimSpace(cmd)
	if cmd == "" {
		return nil
	}
	var args []string
	var cur strings.Builder
	var quote rune
	escaped := false
	for _, r := range cmd {
		switch {
		case escaped:
			cur.WriteRune(r)
			escaped = false
		case r == '\\' && quote != '\'':
			escaped = true
		case quote != 0:
			if r == quote {
				quote = 0
			} else {
				cur.WriteRune(r)
			}
		case r == '"' || r == '\'':
			quote = r
		case r == ' ' || r == '\t':
			if cur.Len() > 0 {
				args = append(args, cur.String())
				cur.Reset()
			}
		default:
			cur.WriteRune(r)
		}
	}
	if cur.Len() > 0 {
		args = append(args, cur.String())
	}
	return args
}
