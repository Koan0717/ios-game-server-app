package api

import (
	"bufio"
	"errors"
	"net/http"
	"os"
	goruntime "runtime"
	"strconv"
	"strings"

	"github.com/koan0717/ios-game-server-app/backend/internal/auth"
	"github.com/koan0717/ios-game-server-app/backend/internal/config"
	"github.com/koan0717/ios-game-server-app/backend/internal/models"
	"github.com/koan0717/ios-game-server-app/backend/internal/store"
	"github.com/koan0717/ios-game-server-app/backend/internal/templates"
)

func (s *Server) handleHealth(w http.ResponseWriter, r *http.Request) {
	dockerAvail := s.mgr.RefreshDockerPing(r.Context())
	hostname, err := os.Hostname()
	if err != nil {
		hostname = "unknown"
	}
	memMb := readTotalMemoryMb()
	cpuCores := goruntime.NumCPU()
	osName := goruntime.GOOS
	arch := goruntime.GOARCH

	if dockerAvail {
		if info, err := s.mgr.Docker().Info(r.Context()); err == nil {
			if info.MemTotal > 0 {
				memMb = info.MemTotal / (1024 * 1024)
			}
			if info.NCPU > 0 {
				cpuCores = info.NCPU
			}
			if info.Name != "" {
				hostname = info.Name
			}
			if info.Architecture != "" {
				arch = info.Architecture
			}
		}
	}

	writeJSON(w, http.StatusOK, models.HealthResponse{
		Status:          "ok",
		Version:         config.AppVersion,
		RuntimeMode:     s.mgr.ContainerMode(),
		DockerAvailable: dockerAvail,
		Hostname:        hostname,
		OS:              osName,
		Arch:            arch,
		TotalMemoryMb:   memMb,
		CPUCores:        cpuCores,
		ActiveServers:   s.store.CountActiveServers(),
	})
}

func (s *Server) handleRegister(w http.ResponseWriter, r *http.Request) {
	var req struct {
		Email       string `json:"email"`
		Password    string `json:"password"`
		DisplayName string `json:"displayName"`
	}
	if err := decodeJSON(r, &req); err != nil {
		writeError(w, http.StatusBadRequest, "invalid JSON payload")
		return
	}
	req.Email = strings.TrimSpace(strings.ToLower(req.Email))
	req.DisplayName = strings.TrimSpace(req.DisplayName)
	if req.Email == "" || !strings.Contains(req.Email, "@") {
		writeError(w, http.StatusBadRequest, "valid email is required")
		return
	}
	if len(req.Password) < 6 {
		writeError(w, http.StatusBadRequest, "password must be at least 6 characters")
		return
	}
	if req.DisplayName == "" {
		req.DisplayName = strings.SplitN(req.Email, "@", 2)[0]
	}

	hash, err := s.auth.HashPassword(req.Password)
	if err != nil {
		writeError(w, http.StatusInternalServerError, "failed to hash password")
		return
	}

	user, err := s.store.CreateUser(models.User{
		Email:        req.Email,
		DisplayName:  req.DisplayName,
		PasswordHash: hash,
	})
	if err != nil {
		if errors.Is(err, store.ErrAlreadyExists) {
			writeError(w, http.StatusConflict, "email already registered")
			return
		}
		writeError(w, http.StatusInternalServerError, "failed to create user")
		return
	}

	token, err := s.auth.IssueToken(user.ID, user.Email)
	if err != nil {
		writeError(w, http.StatusInternalServerError, "failed to issue token")
		return
	}

	writeJSON(w, http.StatusCreated, map[string]any{
		"token": token,
		"user":  user,
	})
}

func (s *Server) handleLogin(w http.ResponseWriter, r *http.Request) {
	var req struct {
		Email    string `json:"email"`
		Password string `json:"password"`
	}
	if err := decodeJSON(r, &req); err != nil {
		writeError(w, http.StatusBadRequest, "invalid JSON payload")
		return
	}

	user, err := s.store.GetUserByEmail(req.Email)
	if err != nil || !s.auth.CheckPassword(user.PasswordHash, req.Password) {
		writeError(w, http.StatusUnauthorized, "invalid email or password")
		return
	}

	token, err := s.auth.IssueToken(user.ID, user.Email)
	if err != nil {
		writeError(w, http.StatusInternalServerError, "failed to issue token")
		return
	}

	writeJSON(w, http.StatusOK, map[string]any{
		"token": token,
		"user":  user,
	})
}

func (s *Server) handleMe(w http.ResponseWriter, r *http.Request) {
	userID, ok := auth.UserIDFromContext(r.Context())
	if !ok {
		writeError(w, http.StatusUnauthorized, "unauthorized")
		return
	}
	user, err := s.store.GetUserByID(userID)
	if err != nil {
		writeError(w, http.StatusUnauthorized, "user not found")
		return
	}
	writeJSON(w, http.StatusOK, map[string]any{"user": user})
}

func (s *Server) handleListTemplates(w http.ResponseWriter, _ *http.Request) {
	writeJSON(w, http.StatusOK, map[string]any{
		"templates": templates.All(),
	})
}

func readTotalMemoryMb() int64 {
	f, err := os.Open("/proc/meminfo")
	if err != nil {
		return 8192
	}
	defer f.Close()
	sc := bufio.NewScanner(f)
	for sc.Scan() {
		line := sc.Text()
		if strings.HasPrefix(line, "MemTotal:") {
			fields := strings.Fields(line)
			if len(fields) >= 2 {
				if kb, err := strconv.ParseInt(fields[1], 10, 64); err == nil {
					return kb / 1024
				}
			}
		}
	}
	return 8192
}
