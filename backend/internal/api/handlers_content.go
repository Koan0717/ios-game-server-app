package api

import (
	"archive/zip"
	"bytes"
	"encoding/base64"
	"encoding/json"
	"fmt"
	"io"
	"net/http"
	"os"
	"path/filepath"
	"sort"
	"strings"
	"time"

	"github.com/koan0717/ios-game-server-app/backend/internal/models"
	"github.com/koan0717/ios-game-server-app/backend/internal/runtime"
)

const (
	maxContentUploadBytes = 64 << 20 // 64 MB
	worldMetaFileName     = ".gameforge-world.json"
	packMetaFileName      = ".gameforge-pack.json"
)

type worldMetaFile struct {
	Name       string    `json:"name"`
	Seed       string    `json:"seed"`
	LevelType  string    `json:"levelType"`
	GameMode   string    `json:"gameMode"`
	Difficulty string    `json:"difficulty"`
	UpdatedAt  time.Time `json:"updatedAt"`
}

type packMetaFile struct {
	Name        string    `json:"name"`
	PackUUID    string    `json:"packUuid"`
	PackVersion string    `json:"packVersion"`
	Description string    `json:"description"`
	Enabled     bool      `json:"enabled"`
	UpdatedAt   time.Time `json:"updatedAt"`
}

type bedrockManifest struct {
	Header struct {
		Name        string `json:"name"`
		Description string `json:"description"`
		UUID        string `json:"uuid"`
		Version     []int  `json:"version"`
	} `json:"header"`
	Modules []struct {
		Type string `json:"type"`
	} `json:"modules"`
}

type bedrockPackRef struct {
	PackID  string `json:"pack_id"`
	Version []int  `json:"version"`
}

func serverEdition(srv *models.GameServer) string {
	if strings.EqualFold(srv.TemplateID, "minecraft-bedrock") {
		return "bedrock"
	}
	return "java"
}

func defaultWorldName(srv *models.GameServer) string {
	if srv.Config.Properties != nil {
		if v := strings.TrimSpace(srv.Config.Properties["level-name"]); v != "" {
			return v
		}
	}
	if serverEdition(srv) == "bedrock" {
		return "Bedrock level"
	}
	return "world"
}

func validCategoriesForEdition(edition string) []string {
	if edition == "bedrock" {
		return []string{"behavior_packs", "resource_packs"}
	}
	return []string{"mods", "resourcepacks", "datapacks"}
}

func isCategoryAllowed(edition, category string) bool {
	for _, c := range validCategoriesForEdition(edition) {
		if c == category {
			return true
		}
	}
	return false
}

func sanitizeEntryName(raw string) string {
	name := strings.TrimSpace(raw)
	name = strings.ReplaceAll(name, "\\", "/")
	name = filepath.Base(name)
	if name == "" || name == "." || name == ".." || name == "/" {
		return ""
	}
	// Strip dangerous control characters
	var b strings.Builder
	for _, r := range name {
		if r < 32 || r == 127 || r == ':' || r == '*' || r == '?' || r == '"' || r == '<' || r == '>' || r == '|' {
			b.WriteRune('_')
		} else {
			b.WriteRune(r)
		}
	}
	out := strings.TrimSpace(b.String())
	if out == "" || out == "." || out == ".." {
		return ""
	}
	return out
}

func ensureWithinDir(baseDir, target string) error {
	absBase, err := filepath.Abs(baseDir)
	if err != nil {
		return err
	}
	absTarget, err := filepath.Abs(target)
	if err != nil {
		return err
	}
	rel, err := filepath.Rel(absBase, absTarget)
	if err != nil {
		return err
	}
	if rel == ".." || strings.HasPrefix(rel, ".."+string(filepath.Separator)) {
		return fmt.Errorf("path escapes base directory")
	}
	return nil
}

func (s *Server) serverRootDir(serverID string) (string, error) {
	safeID := sanitizeEntryName(serverID)
	if safeID == "" {
		return "", fmt.Errorf("invalid server id")
	}
	root := filepath.Join(s.cfg.DataDir, "servers", safeID)
	if err := ensureWithinDir(filepath.Join(s.cfg.DataDir, "servers"), root); err != nil {
		return "", err
	}
	if err := os.MkdirAll(root, 0o755); err != nil {
		return "", err
	}
	return root, nil
}

func worldsBaseDir(srvRoot, edition string) string {
	if edition == "bedrock" {
		return filepath.Join(srvRoot, "worlds")
	}
	return srvRoot
}

func activeWorldDir(srvRoot string, srv *models.GameServer) string {
	edition := serverEdition(srv)
	return filepath.Join(worldsBaseDir(srvRoot, edition), defaultWorldName(srv))
}

func categoryDir(srvRoot string, srv *models.GameServer, category string) string {
	if serverEdition(srv) == "java" && category == "datapacks" {
		return filepath.Join(activeWorldDir(srvRoot, srv), "datapacks")
	}
	return filepath.Join(srvRoot, category)
}

func dirSizeBytes(dir string) int64 {
	var total int64
	_ = filepath.Walk(dir, func(_ string, info os.FileInfo, err error) error {
		if err != nil || info == nil || info.IsDir() {
			return nil
		}
		total += info.Size()
		return nil
	})
	return total
}

func extractZipSafely(data []byte, destDir string, maxBytes int64) error {
	zr, err := zip.NewReader(bytes.NewReader(data), int64(len(data)))
	if err != nil {
		return err
	}
	if err := os.MkdirAll(destDir, 0o755); err != nil {
		return err
	}
	var written int64
	for _, f := range zr.File {
		name := strings.ReplaceAll(f.Name, "\\", "/")
		if strings.HasPrefix(name, "/") || strings.Contains(name, "..") {
			return fmt.Errorf("unsafe zip entry path: %s", f.Name)
		}
		clean := filepath.Clean(filepath.FromSlash(name))
		if clean == "." || clean == "" {
			continue
		}
		target := filepath.Join(destDir, clean)
		if err := ensureWithinDir(destDir, target); err != nil {
			return fmt.Errorf("unsafe zip entry target: %s", f.Name)
		}
		if f.FileInfo().IsDir() {
			if err := os.MkdirAll(target, 0o755); err != nil {
				return err
			}
			continue
		}
		if err := os.MkdirAll(filepath.Dir(target), 0o755); err != nil {
			return err
		}
		rc, err := f.Open()
		if err != nil {
			return err
		}
		out, err := os.OpenFile(target, os.O_CREATE|os.O_TRUNC|os.O_WRONLY, 0o644)
		if err != nil {
			_ = rc.Close()
			return err
		}
		remaining := maxBytes - written
		if remaining < 0 {
			_ = rc.Close()
			_ = out.Close()
			return fmt.Errorf("extracted archive exceeds maximum allowed size")
		}
		n, copyErr := io.Copy(out, io.LimitReader(rc, remaining+1))
		_ = rc.Close()
		_ = out.Close()
		if copyErr != nil {
			return copyErr
		}
		written += n
		if written > maxBytes {
			return fmt.Errorf("extracted archive exceeds maximum allowed size")
		}
	}
	return nil
}

func readWorldMeta(worldDir string, fallbackName string) worldMetaFile {
	meta := worldMetaFile{
		Name:       fallbackName,
		LevelType:  "default",
		GameMode:   "survival",
		Difficulty: "normal",
	}
	if raw, err := os.ReadFile(filepath.Join(worldDir, worldMetaFileName)); err == nil {
		_ = json.Unmarshal(raw, &meta)
		if strings.TrimSpace(meta.Name) == "" {
			meta.Name = fallbackName
		}
	}
	if info, err := os.Stat(worldDir); err == nil && meta.UpdatedAt.IsZero() {
		meta.UpdatedAt = info.ModTime().UTC()
	}
	return meta
}

func writeWorldMeta(worldDir string, meta worldMetaFile) error {
	if err := os.MkdirAll(worldDir, 0o755); err != nil {
		return err
	}
	if meta.UpdatedAt.IsZero() {
		meta.UpdatedAt = time.Now().UTC()
	}
	raw, err := json.MarshalIndent(meta, "", "  ")
	if err != nil {
		return err
	}
	return os.WriteFile(filepath.Join(worldDir, worldMetaFileName), raw, 0o644)
}

func buildWorldList(srvRoot string, srv *models.GameServer) ([]models.ServerWorld, string, error) {
	edition := serverEdition(srv)
	active := defaultWorldName(srv)
	base := worldsBaseDir(srvRoot, edition)
	if err := os.MkdirAll(base, 0o755); err != nil {
		return nil, active, err
	}
	// Ensure default active world directory exists
	activeDir := filepath.Join(base, sanitizeEntryName(active))
	if _, err := os.Stat(activeDir); os.IsNotExist(err) {
		_ = os.MkdirAll(activeDir, 0o755)
		gm := "survival"
		diff := "normal"
		if srv.Config.Properties != nil {
			if v := strings.TrimSpace(srv.Config.Properties["gamemode"]); v != "" {
				gm = v
			}
			if v := strings.TrimSpace(srv.Config.Properties["difficulty"]); v != "" {
				diff = v
			}
		}
		_ = writeWorldMeta(activeDir, worldMetaFile{
			Name:       active,
			LevelType:  "default",
			GameMode:   gm,
			Difficulty: diff,
			UpdatedAt:  time.Now().UTC(),
		})
		if edition == "bedrock" {
			_ = os.WriteFile(filepath.Join(activeDir, "levelname.txt"), []byte(active), 0o644)
		}
	}

	entries, err := os.ReadDir(base)
	if err != nil {
		return nil, active, err
	}
	skipDirs := map[string]bool{
		"mods":           true,
		"resourcepacks":  true,
		"datapacks":      true,
		"behavior_packs": true,
		"resource_packs": true,
		"logs":           true,
		"config":         true,
		"libraries":      true,
		"versions":       true,
		"backups":        true,
		"worlds":         true,
		"plugins":        true,
	}
	worlds := make([]models.ServerWorld, 0, len(entries))
	for _, e := range entries {
		if !e.IsDir() {
			continue
		}
		name := e.Name()
		if edition == "java" && skipDirs[strings.ToLower(name)] {
			continue
		}
		wDir := filepath.Join(base, name)
		if edition == "java" && name != active {
			_, hasMeta := os.Stat(filepath.Join(wDir, worldMetaFileName))
			_, hasLevel := os.Stat(filepath.Join(wDir, "level.dat"))
			if hasMeta != nil && hasLevel != nil {
				continue
			}
		}
		meta := readWorldMeta(wDir, name)
		worlds = append(worlds, models.ServerWorld{
			ID:         name,
			Name:       name,
			Edition:    edition,
			Path:       wDir,
			Active:     name == active,
			SizeBytes:  dirSizeBytes(wDir),
			Seed:       meta.Seed,
			LevelType:  meta.LevelType,
			GameMode:   meta.GameMode,
			Difficulty: meta.Difficulty,
			UpdatedAt:  meta.UpdatedAt,
		})
	}
	sort.Slice(worlds, func(i, j int) bool {
		if worlds[i].Active != worlds[j].Active {
			return worlds[i].Active
		}
		return strings.ToLower(worlds[i].Name) < strings.ToLower(worlds[j].Name)
	})
	return worlds, active, nil
}

func (s *Server) handleListWorlds(w http.ResponseWriter, r *http.Request) {
	id := r.PathValue("id")
	srv, err := s.store.GetServer(id)
	if err != nil {
		writeError(w, http.StatusNotFound, "server not found")
		return
	}
	srvRoot, err := s.serverRootDir(srv.ID)
	if err != nil {
		writeError(w, http.StatusInternalServerError, err.Error())
		return
	}
	worlds, active, err := buildWorldList(srvRoot, &srv)
	if err != nil {
		writeError(w, http.StatusInternalServerError, "failed to list worlds: "+err.Error())
		return
	}
	writeJSON(w, http.StatusOK, map[string]any{
		"edition":     serverEdition(&srv),
		"activeWorld": active,
		"worlds":      worlds,
	})
}

func (s *Server) handleCreateWorld(w http.ResponseWriter, r *http.Request) {
	id := r.PathValue("id")
	srv, err := s.store.GetServer(id)
	if err != nil {
		writeError(w, http.StatusNotFound, "server not found")
		return
	}
	var req struct {
		Name       string `json:"name"`
		Seed       string `json:"seed"`
		LevelType  string `json:"levelType"`
		GameMode   string `json:"gameMode"`
		Difficulty string `json:"difficulty"`
		Activate   bool   `json:"activate"`
	}
	if err := decodeJSON(r, &req); err != nil {
		writeError(w, http.StatusBadRequest, "invalid JSON payload")
		return
	}
	worldName := sanitizeEntryName(req.Name)
	if worldName == "" {
		writeError(w, http.StatusBadRequest, "world name is required")
		return
	}
	if req.LevelType == "" {
		req.LevelType = "default"
	}
	if req.GameMode == "" {
		req.GameMode = "survival"
	}
	if req.Difficulty == "" {
		req.Difficulty = "normal"
	}

	srvRoot, err := s.serverRootDir(srv.ID)
	if err != nil {
		writeError(w, http.StatusInternalServerError, err.Error())
		return
	}
	edition := serverEdition(&srv)
	base := worldsBaseDir(srvRoot, edition)
	target := filepath.Join(base, worldName)
	if err := ensureWithinDir(base, target); err != nil {
		writeError(w, http.StatusBadRequest, "invalid world name")
		return
	}
	meta := worldMetaFile{
		Name:       worldName,
		Seed:       strings.TrimSpace(req.Seed),
		LevelType:  strings.TrimSpace(req.LevelType),
		GameMode:   strings.TrimSpace(req.GameMode),
		Difficulty: strings.TrimSpace(req.Difficulty),
		UpdatedAt:  time.Now().UTC(),
	}
	if err := writeWorldMeta(target, meta); err != nil {
		writeError(w, http.StatusInternalServerError, "failed to create world: "+err.Error())
		return
	}
	if edition == "bedrock" {
		_ = os.WriteFile(filepath.Join(target, "levelname.txt"), []byte(worldName), 0o644)
	}

	if req.Activate {
		_, err = s.store.UpdateServer(srv.ID, func(cur *models.GameServer) {
			if cur.Config.Properties == nil {
				cur.Config.Properties = map[string]string{}
			}
			cur.Config.Properties["level-name"] = worldName
			if meta.Seed != "" {
				cur.Config.Properties["level-seed"] = meta.Seed
			}
			cur.Config.Properties["gamemode"] = meta.GameMode
			cur.Config.Properties["difficulty"] = meta.Difficulty
		})
		if err == nil {
			if updated, gErr := s.store.GetServer(srv.ID); gErr == nil {
				srv = updated
				if syncer, ok := s.mgr.ForServer(&srv).(runtime.ConfigSyncer); ok {
				syncer.SyncConfig(&srv)
			}
			}
		}
	}

	world := models.ServerWorld{
		ID:         worldName,
		Name:       worldName,
		Edition:    edition,
		Path:       target,
		Active:     req.Activate || worldName == defaultWorldName(&srv),
		SizeBytes:  dirSizeBytes(target),
		Seed:       meta.Seed,
		LevelType:  meta.LevelType,
		GameMode:   meta.GameMode,
		Difficulty: meta.Difficulty,
		UpdatedAt:  meta.UpdatedAt,
	}
	writeJSON(w, http.StatusCreated, map[string]any{"world": world})
}

func (s *Server) handleActivateWorld(w http.ResponseWriter, r *http.Request) {
	id := r.PathValue("id")
	worldName := sanitizeEntryName(r.PathValue("worldName"))
	srv, err := s.store.GetServer(id)
	if err != nil {
		writeError(w, http.StatusNotFound, "server not found")
		return
	}
	if worldName == "" {
		writeError(w, http.StatusBadRequest, "invalid world name")
		return
	}
	srvRoot, err := s.serverRootDir(srv.ID)
	if err != nil {
		writeError(w, http.StatusInternalServerError, err.Error())
		return
	}
	edition := serverEdition(&srv)
	target := filepath.Join(worldsBaseDir(srvRoot, edition), worldName)
	if err := ensureWithinDir(worldsBaseDir(srvRoot, edition), target); err != nil {
		writeError(w, http.StatusBadRequest, "invalid world path")
		return
	}
	if _, err := os.Stat(target); os.IsNotExist(err) {
		writeError(w, http.StatusNotFound, "world not found")
		return
	}
	updated, err := s.store.UpdateServer(srv.ID, func(cur *models.GameServer) {
		if cur.Config.Properties == nil {
			cur.Config.Properties = map[string]string{}
		}
		cur.Config.Properties["level-name"] = worldName
	})
	if err != nil {
		writeError(w, http.StatusInternalServerError, "failed to activate world")
		return
	}
	if syncer, ok := s.mgr.ForServer(&updated).(runtime.ConfigSyncer); ok {
		syncer.SyncConfig(&updated)
	}
	worlds, active, err := buildWorldList(srvRoot, &updated)
	if err != nil {
		writeError(w, http.StatusInternalServerError, err.Error())
		return
	}
	writeJSON(w, http.StatusOK, map[string]any{
		"edition":     edition,
		"activeWorld": active,
		"worlds":      worlds,
	})
}

func (s *Server) handleBackupWorld(w http.ResponseWriter, r *http.Request) {
	id := r.PathValue("id")
	worldName := sanitizeEntryName(r.PathValue("worldName"))
	srv, err := s.store.GetServer(id)
	if err != nil {
		writeError(w, http.StatusNotFound, "server not found")
		return
	}
	var req struct {
		Label string `json:"label"`
	}
	if r.Body != nil && r.ContentLength != 0 {
		_ = decodeJSON(r, &req)
	}
	label := strings.TrimSpace(req.Label)
	if label == "" {
		if worldName == "" {
			worldName = defaultWorldName(&srv)
		}
		label = "ワールド: " + worldName
	}
	rec, err := s.mgr.ForServer(&srv).CreateBackup(r.Context(), &srv, label)
	if err != nil {
		writeError(w, http.StatusInternalServerError, "failed to backup world: "+err.Error())
		return
	}
	if err := s.store.AddBackup(rec); err != nil {
		writeError(w, http.StatusInternalServerError, "failed to record backup")
		return
	}
	writeJSON(w, http.StatusCreated, map[string]any{"backup": rec})
}

func (s *Server) handleDeleteWorld(w http.ResponseWriter, r *http.Request) {
	id := r.PathValue("id")
	worldName := sanitizeEntryName(r.PathValue("worldName"))
	srv, err := s.store.GetServer(id)
	if err != nil {
		writeError(w, http.StatusNotFound, "server not found")
		return
	}
	if worldName == "" {
		writeError(w, http.StatusBadRequest, "invalid world name")
		return
	}
	if worldName == defaultWorldName(&srv) {
		writeError(w, http.StatusBadRequest, "cannot delete active world")
		return
	}
	srvRoot, err := s.serverRootDir(srv.ID)
	if err != nil {
		writeError(w, http.StatusInternalServerError, err.Error())
		return
	}
	base := worldsBaseDir(srvRoot, serverEdition(&srv))
	target := filepath.Join(base, worldName)
	if err := ensureWithinDir(base, target); err != nil {
		writeError(w, http.StatusBadRequest, "invalid world path")
		return
	}
	if err := os.RemoveAll(target); err != nil {
		writeError(w, http.StatusInternalServerError, "failed to delete world")
		return
	}
	writeJSON(w, http.StatusOK, map[string]any{"deleted": worldName})
}

func readUploadPayload(r *http.Request) (category, worldName, fileName string, data []byte, activate bool, err error) {
	ct := strings.ToLower(r.Header.Get("Content-Type"))
	if strings.HasPrefix(ct, "multipart/form-data") {
		if err = r.ParseMultipartForm(maxContentUploadBytes); err != nil {
			return
		}
		category = strings.TrimSpace(r.FormValue("category"))
		worldName = strings.TrimSpace(r.FormValue("worldName"))
		activate = strings.EqualFold(r.FormValue("activate"), "true") || r.FormValue("activate") == "1"
		fh, hdr, fErr := r.FormFile("file")
		if fErr != nil {
			err = fErr
			return
		}
		defer fh.Close()
		fileName = hdr.Filename
		data, err = io.ReadAll(io.LimitReader(fh, maxContentUploadBytes+1))
		if int64(len(data)) > maxContentUploadBytes {
			err = fmt.Errorf("file exceeds 64MB limit")
		}
		return
	}
	var req struct {
		Category      string `json:"category"`
		WorldName     string `json:"worldName"`
		FileName      string `json:"fileName"`
		ContentBase64 string `json:"contentBase64"`
		Activate      bool   `json:"activate"`
	}
	if err = decodeJSON(r, &req); err != nil {
		return
	}
	category = strings.TrimSpace(req.Category)
	worldName = strings.TrimSpace(req.WorldName)
	fileName = strings.TrimSpace(req.FileName)
	activate = req.Activate
	if req.ContentBase64 != "" {
		data, err = base64.StdEncoding.DecodeString(req.ContentBase64)
		if err != nil {
			return
		}
	}
	if int64(len(data)) > maxContentUploadBytes {
		err = fmt.Errorf("file exceeds 64MB limit")
	}
	return
}

func (s *Server) handleImportWorld(w http.ResponseWriter, r *http.Request) {
	id := r.PathValue("id")
	srv, err := s.store.GetServer(id)
	if err != nil {
		writeError(w, http.StatusNotFound, "server not found")
		return
	}
	_, reqWorldName, fileName, data, activate, err := readUploadPayload(r)
	if err != nil {
		writeError(w, http.StatusBadRequest, "invalid world upload: "+err.Error())
		return
	}
	baseName := reqWorldName
	if baseName == "" {
		baseName = strings.TrimSuffix(sanitizeEntryName(fileName), filepath.Ext(fileName))
	}
	worldName := sanitizeEntryName(baseName)
	if worldName == "" {
		writeError(w, http.StatusBadRequest, "worldName or fileName is required")
		return
	}
	if len(data) == 0 {
		writeError(w, http.StatusBadRequest, "world archive is empty")
		return
	}
	srvRoot, err := s.serverRootDir(srv.ID)
	if err != nil {
		writeError(w, http.StatusInternalServerError, err.Error())
		return
	}
	edition := serverEdition(&srv)
	base := worldsBaseDir(srvRoot, edition)
	target := filepath.Join(base, worldName)
	if err := ensureWithinDir(base, target); err != nil {
		writeError(w, http.StatusBadRequest, "invalid world path")
		return
	}
	if err := extractZipSafely(data, target, maxContentUploadBytes); err != nil {
		writeError(w, http.StatusBadRequest, "failed to extract world archive: "+err.Error())
		return
	}
	meta := readWorldMeta(target, worldName)
	meta.Name = worldName
	meta.UpdatedAt = time.Now().UTC()
	_ = writeWorldMeta(target, meta)
	if edition == "bedrock" {
		_ = os.WriteFile(filepath.Join(target, "levelname.txt"), []byte(worldName), 0o644)
	}
	if activate {
		_, _ = s.store.UpdateServer(srv.ID, func(cur *models.GameServer) {
			if cur.Config.Properties == nil {
				cur.Config.Properties = map[string]string{}
			}
			cur.Config.Properties["level-name"] = worldName
		})
		if updated, gErr := s.store.GetServer(srv.ID); gErr == nil {
			srv = updated
			if syncer, ok := s.mgr.ForServer(&srv).(runtime.ConfigSyncer); ok {
				syncer.SyncConfig(&srv)
			}
		}
	}
	writeJSON(w, http.StatusCreated, map[string]any{
		"world": models.ServerWorld{
			ID:         worldName,
			Name:       worldName,
			Edition:    edition,
			Path:       target,
			Active:     activate || worldName == defaultWorldName(&srv),
			SizeBytes:  dirSizeBytes(target),
			Seed:       meta.Seed,
			LevelType:  meta.LevelType,
			GameMode:   meta.GameMode,
			Difficulty: meta.Difficulty,
			UpdatedAt:  meta.UpdatedAt,
		},
	})
}

func bedrockWorldPacksFile(worldDir, category string) string {
	if category == "behavior_packs" {
		return filepath.Join(worldDir, "world_behavior_packs.json")
	}
	return filepath.Join(worldDir, "world_resource_packs.json")
}

func readBedrockPackRefs(path string) []bedrockPackRef {
	raw, err := os.ReadFile(path)
	if err != nil {
		return []bedrockPackRef{}
	}
	var refs []bedrockPackRef
	if err := json.Unmarshal(raw, &refs); err != nil {
		return []bedrockPackRef{}
	}
	return refs
}

func writeBedrockPackRefs(path string, refs []bedrockPackRef) error {
	if err := os.MkdirAll(filepath.Dir(path), 0o755); err != nil {
		return err
	}
	raw, err := json.MarshalIndent(refs, "", "  ")
	if err != nil {
		return err
	}
	return os.WriteFile(path, raw, 0o644)
}

func parseBedrockManifest(dir string) (*bedrockManifest, error) {
	candidates := []string{filepath.Join(dir, "manifest.json")}
	if entries, err := os.ReadDir(dir); err == nil {
		for _, e := range entries {
			if e.IsDir() {
				candidates = append(candidates, filepath.Join(dir, e.Name(), "manifest.json"))
			}
		}
	}
	for _, p := range candidates {
		raw, err := os.ReadFile(p)
		if err != nil {
			continue
		}
		var m bedrockManifest
		if err := json.Unmarshal(raw, &m); err == nil && m.Header.UUID != "" {
			return &m, nil
		}
	}
	return nil, fmt.Errorf("manifest.json not found")
}

func formatVersionSlice(ver []int) string {
	if len(ver) == 0 {
		return ""
	}
	parts := make([]string, len(ver))
	for i, n := range ver {
		parts[i] = fmt.Sprintf("%d", n)
	}
	return strings.Join(parts, ".")
}

func makeContentItemID(category, fileName string) string {
	return base64.RawURLEncoding.EncodeToString([]byte(category + "\n" + fileName))
}

func parseContentItemID(itemID string) (category, fileName string, err error) {
	raw, err := base64.RawURLEncoding.DecodeString(itemID)
	if err != nil {
		return "", "", err
	}
	parts := strings.SplitN(string(raw), "\n", 2)
	if len(parts) != 2 {
		return "", "", fmt.Errorf("invalid item id")
	}
	cat := strings.TrimSpace(parts[0])
	fn := sanitizeEntryName(parts[1])
	if fn == "" {
		return "", "", fmt.Errorf("invalid file name")
	}
	return cat, fn, nil
}

func readPackMeta(path string) (packMetaFile, bool) {
	raw, err := os.ReadFile(filepath.Join(path, packMetaFileName))
	if err != nil {
		raw, err = os.ReadFile(path + packMetaFileName)
		if err != nil {
			return packMetaFile{}, false
		}
	}
	var m packMetaFile
	if err := json.Unmarshal(raw, &m); err != nil {
		return packMetaFile{}, false
	}
	return m, true
}

func listCategoryItems(srvRoot string, srv *models.GameServer, category string) ([]models.ServerContentItem, error) {
	dir := categoryDir(srvRoot, srv, category)
	if err := os.MkdirAll(dir, 0o755); err != nil {
		return nil, err
	}
	edition := serverEdition(srv)
	activeUUIDs := map[string]bool{}
	if edition == "bedrock" {
		refs := readBedrockPackRefs(bedrockWorldPacksFile(activeWorldDir(srvRoot, srv), category))
		for _, ref := range refs {
			activeUUIDs[strings.ToLower(ref.PackID)] = true
		}
	}
	entries, err := os.ReadDir(dir)
	if err != nil {
		return nil, err
	}
	items := make([]models.ServerContentItem, 0, len(entries))
	for _, e := range entries {
		name := e.Name()
		if strings.HasSuffix(name, packMetaFileName) || strings.HasPrefix(name, ".") {
			continue
		}
		fullPath := filepath.Join(dir, name)
		info, _ := e.Info()
		size := int64(0)
		updatedAt := time.Now().UTC()
		if info != nil {
			updatedAt = info.ModTime().UTC()
			if e.IsDir() {
				size = dirSizeBytes(fullPath)
			} else {
				size = info.Size()
			}
		}

		enabled := true
		displayName := name
		packUUID := ""
		packVer := ""
		desc := ""

		if edition == "bedrock" {
			if e.IsDir() {
				if m, err := parseBedrockManifest(fullPath); err == nil {
					if strings.TrimSpace(m.Header.Name) != "" {
						displayName = m.Header.Name
					}
					packUUID = m.Header.UUID
					packVer = formatVersionSlice(m.Header.Version)
					desc = m.Header.Description
					enabled = activeUUIDs[strings.ToLower(packUUID)]
				} else if meta, ok := readPackMeta(fullPath); ok {
					displayName = meta.Name
					packUUID = meta.PackUUID
					packVer = meta.PackVersion
					desc = meta.Description
					enabled = meta.Enabled
				}
			} else {
				if meta, ok := readPackMeta(fullPath); ok {
					displayName = meta.Name
					packUUID = meta.PackUUID
					packVer = meta.PackVersion
					desc = meta.Description
					enabled = meta.Enabled
				}
			}
		} else {
			if strings.HasSuffix(name, ".disabled") {
				enabled = false
				displayName = strings.TrimSuffix(name, ".disabled")
			}
		}

		items = append(items, models.ServerContentItem{
			ID:          makeContentItemID(category, name),
			Category:    category,
			Name:        displayName,
			FileName:    name,
			SizeBytes:   size,
			Enabled:     enabled,
			PackUUID:    packUUID,
			PackVersion: packVer,
			Description: desc,
			UpdatedAt:   updatedAt,
		})
	}
	sort.Slice(items, func(i, j int) bool {
		if items[i].Category != items[j].Category {
			return items[i].Category < items[j].Category
		}
		return strings.ToLower(items[i].Name) < strings.ToLower(items[j].Name)
	})
	return items, nil
}

func (s *Server) handleListContent(w http.ResponseWriter, r *http.Request) {
	id := r.PathValue("id")
	srv, err := s.store.GetServer(id)
	if err != nil {
		writeError(w, http.StatusNotFound, "server not found")
		return
	}
	srvRoot, err := s.serverRootDir(srv.ID)
	if err != nil {
		writeError(w, http.StatusInternalServerError, err.Error())
		return
	}
	edition := serverEdition(&srv)
	filterCat := strings.TrimSpace(r.URL.Query().Get("category"))
	cats := validCategoriesForEdition(edition)
	if filterCat != "" {
		if !isCategoryAllowed(edition, filterCat) {
			writeError(w, http.StatusBadRequest, "unsupported category for "+edition)
			return
		}
		cats = []string{filterCat}
	}
	all := make([]models.ServerContentItem, 0)
	for _, cat := range cats {
		items, err := listCategoryItems(srvRoot, &srv, cat)
		if err != nil {
			writeError(w, http.StatusInternalServerError, err.Error())
			return
		}
		all = append(all, items...)
	}
	writeJSON(w, http.StatusOK, map[string]any{
		"edition":    edition,
		"categories": validCategoriesForEdition(edition),
		"items":      all,
	})
}

func registerBedrockPackRef(worldDir, category string, m *bedrockManifest) error {
	refPath := bedrockWorldPacksFile(worldDir, category)
	refs := readBedrockPackRefs(refPath)
	for _, existing := range refs {
		if strings.EqualFold(existing.PackID, m.Header.UUID) {
			return nil
		}
	}
	ver := m.Header.Version
	if len(ver) == 0 {
		ver = []int{1, 0, 0}
	}
	refs = append(refs, bedrockPackRef{PackID: m.Header.UUID, Version: ver})
	return writeBedrockPackRefs(refPath, refs)
}

func unregisterBedrockPackRef(worldDir, category, uuid string) error {
	if uuid == "" {
		return nil
	}
	refPath := bedrockWorldPacksFile(worldDir, category)
	refs := readBedrockPackRefs(refPath)
	next := make([]bedrockPackRef, 0, len(refs))
	for _, r := range refs {
		if !strings.EqualFold(r.PackID, uuid) {
			next = append(next, r)
		}
	}
	return writeBedrockPackRefs(refPath, next)
}

func (s *Server) handleUploadContent(w http.ResponseWriter, r *http.Request) {
	id := r.PathValue("id")
	srv, err := s.store.GetServer(id)
	if err != nil {
		writeError(w, http.StatusNotFound, "server not found")
		return
	}
	edition := serverEdition(&srv)
	category, _, rawFileName, data, _, err := readUploadPayload(r)
	if err != nil {
		writeError(w, http.StatusBadRequest, "invalid upload payload: "+err.Error())
		return
	}
	if !isCategoryAllowed(edition, category) {
		writeError(w, http.StatusBadRequest, "unsupported category for "+edition)
		return
	}
	fileName := sanitizeEntryName(rawFileName)
	if fileName == "" {
		writeError(w, http.StatusBadRequest, "fileName is required")
		return
	}
	srvRoot, err := s.serverRootDir(srv.ID)
	if err != nil {
		writeError(w, http.StatusInternalServerError, err.Error())
		return
	}
	targetDir := categoryDir(srvRoot, &srv, category)
	if err := os.MkdirAll(targetDir, 0o755); err != nil {
		writeError(w, http.StatusInternalServerError, err.Error())
		return
	}

	now := time.Now().UTC()
	lower := strings.ToLower(fileName)

	// Bedrock BP/RP: extract .mcpack / .mcaddon / .zip safely and register manifest UUID
	if edition == "bedrock" && (strings.HasSuffix(lower, ".mcpack") || strings.HasSuffix(lower, ".mcaddon") || strings.HasSuffix(lower, ".zip")) {
		folderName := sanitizeEntryName(strings.TrimSuffix(fileName, filepath.Ext(fileName)))
		if folderName == "" {
			folderName = "pack"
		}
		packDir := filepath.Join(targetDir, folderName)
		if err := ensureWithinDir(targetDir, packDir); err != nil {
			writeError(w, http.StatusBadRequest, "invalid pack path")
			return
		}
		if err := extractZipSafely(data, packDir, maxContentUploadBytes); err == nil {
			displayName := folderName
			packUUID := ""
			packVer := ""
			desc := ""
			if m, mErr := parseBedrockManifest(packDir); mErr == nil {
				if strings.TrimSpace(m.Header.Name) != "" {
					displayName = m.Header.Name
				}
				packUUID = m.Header.UUID
				packVer = formatVersionSlice(m.Header.Version)
				desc = m.Header.Description
				_ = registerBedrockPackRef(activeWorldDir(srvRoot, &srv), category, m)
			} else {
				meta := packMetaFile{
					Name:      displayName,
					Enabled:   true,
					UpdatedAt: now,
				}
				rawMeta, _ := json.MarshalIndent(meta, "", "  ")
				_ = os.WriteFile(filepath.Join(packDir, packMetaFileName), rawMeta, 0o644)
			}
			writeJSON(w, http.StatusCreated, map[string]any{
				"item": models.ServerContentItem{
					ID:          makeContentItemID(category, folderName),
					Category:    category,
					Name:        displayName,
					FileName:    folderName,
					SizeBytes:   dirSizeBytes(packDir),
					Enabled:     true,
					PackUUID:    packUUID,
					PackVersion: packVer,
					Description: desc,
					UpdatedAt:   now,
				},
			})
			return
		} else if strings.Contains(err.Error(), "unsafe zip") {
			writeError(w, http.StatusBadRequest, err.Error())
			return
		}
		// Non-zip fallback: store raw file with sidecar metadata below
	}

	destPath := filepath.Join(targetDir, fileName)
	if err := ensureWithinDir(targetDir, destPath); err != nil {
		writeError(w, http.StatusBadRequest, "invalid target path")
		return
	}
	if err := os.WriteFile(destPath, data, 0o644); err != nil {
		writeError(w, http.StatusInternalServerError, "failed to write content file")
		return
	}
	if edition == "bedrock" {
		meta := packMetaFile{
			Name:      fileName,
			Enabled:   true,
			UpdatedAt: now,
		}
		rawMeta, _ := json.MarshalIndent(meta, "", "  ")
		_ = os.WriteFile(destPath+packMetaFileName, rawMeta, 0o644)
	}
	writeJSON(w, http.StatusCreated, map[string]any{
		"item": models.ServerContentItem{
			ID:        makeContentItemID(category, fileName),
			Category:  category,
			Name:      fileName,
			FileName:  fileName,
			SizeBytes: int64(len(data)),
			Enabled:   true,
			UpdatedAt: now,
		},
	})
}

func (s *Server) handleToggleContent(w http.ResponseWriter, r *http.Request) {
	id := r.PathValue("id")
	srv, err := s.store.GetServer(id)
	if err != nil {
		writeError(w, http.StatusNotFound, "server not found")
		return
	}
	category, fileName, err := parseContentItemID(r.PathValue("itemId"))
	if err != nil {
		writeError(w, http.StatusBadRequest, "invalid item id")
		return
	}
	edition := serverEdition(&srv)
	if !isCategoryAllowed(edition, category) {
		writeError(w, http.StatusBadRequest, "unsupported category for "+edition)
		return
	}
	srvRoot, err := s.serverRootDir(srv.ID)
	if err != nil {
		writeError(w, http.StatusInternalServerError, err.Error())
		return
	}
	dir := categoryDir(srvRoot, &srv, category)
	fullPath := filepath.Join(dir, fileName)
	if err := ensureWithinDir(dir, fullPath); err != nil {
		writeError(w, http.StatusBadRequest, "invalid item path")
		return
	}
	info, err := os.Stat(fullPath)
	if err != nil {
		writeError(w, http.StatusNotFound, "content item not found")
		return
	}

	if edition == "bedrock" {
		wDir := activeWorldDir(srvRoot, &srv)
		if info.IsDir() {
			if m, mErr := parseBedrockManifest(fullPath); mErr == nil {
				refs := readBedrockPackRefs(bedrockWorldPacksFile(wDir, category))
				currentlyOn := false
				for _, ref := range refs {
					if strings.EqualFold(ref.PackID, m.Header.UUID) {
						currentlyOn = true
						break
					}
				}
				if currentlyOn {
					_ = unregisterBedrockPackRef(wDir, category, m.Header.UUID)
				} else {
					_ = registerBedrockPackRef(wDir, category, m)
				}
				writeJSON(w, http.StatusOK, map[string]any{
					"item": models.ServerContentItem{
						ID:          makeContentItemID(category, fileName),
						Category:    category,
						Name:        m.Header.Name,
						FileName:    fileName,
						SizeBytes:   dirSizeBytes(fullPath),
						Enabled:     !currentlyOn,
						PackUUID:    m.Header.UUID,
						PackVersion: formatVersionSlice(m.Header.Version),
						Description: m.Header.Description,
						UpdatedAt:   time.Now().UTC(),
					},
				})
				return
			}
		}
		meta, ok := readPackMeta(fullPath)
		if !ok {
			meta = packMetaFile{Name: fileName, Enabled: true}
		}
		meta.Enabled = !meta.Enabled
		meta.UpdatedAt = time.Now().UTC()
		rawMeta, _ := json.MarshalIndent(meta, "", "  ")
		metaPath := fullPath + packMetaFileName
		if info.IsDir() {
			metaPath = filepath.Join(fullPath, packMetaFileName)
		}
		_ = os.WriteFile(metaPath, rawMeta, 0o644)
		writeJSON(w, http.StatusOK, map[string]any{
			"item": models.ServerContentItem{
				ID:        makeContentItemID(category, fileName),
				Category:  category,
				Name:      meta.Name,
				FileName:  fileName,
				SizeBytes: info.Size(),
				Enabled:   meta.Enabled,
				UpdatedAt: meta.UpdatedAt,
			},
		})
		return
	}

	// Java: toggle `.disabled` suffix
	var nextName string
	var nextEnabled bool
	if strings.HasSuffix(fileName, ".disabled") {
		nextName = strings.TrimSuffix(fileName, ".disabled")
		nextEnabled = true
	} else {
		nextName = fileName + ".disabled"
		nextEnabled = false
	}
	nextPath := filepath.Join(dir, nextName)
	if err := ensureWithinDir(dir, nextPath); err != nil {
		writeError(w, http.StatusBadRequest, "invalid target path")
		return
	}
	if err := os.Rename(fullPath, nextPath); err != nil {
		writeError(w, http.StatusInternalServerError, "failed to toggle item: "+err.Error())
		return
	}
	writeJSON(w, http.StatusOK, map[string]any{
		"item": models.ServerContentItem{
			ID:        makeContentItemID(category, nextName),
			Category:  category,
			Name:      strings.TrimSuffix(nextName, ".disabled"),
			FileName:  nextName,
			SizeBytes: info.Size(),
			Enabled:   nextEnabled,
			UpdatedAt: time.Now().UTC(),
		},
	})
}

func (s *Server) handleDeleteContent(w http.ResponseWriter, r *http.Request) {
	id := r.PathValue("id")
	srv, err := s.store.GetServer(id)
	if err != nil {
		writeError(w, http.StatusNotFound, "server not found")
		return
	}
	category, fileName, err := parseContentItemID(r.PathValue("itemId"))
	if err != nil {
		writeError(w, http.StatusBadRequest, "invalid item id")
		return
	}
	edition := serverEdition(&srv)
	if !isCategoryAllowed(edition, category) {
		writeError(w, http.StatusBadRequest, "unsupported category for "+edition)
		return
	}
	srvRoot, err := s.serverRootDir(srv.ID)
	if err != nil {
		writeError(w, http.StatusInternalServerError, err.Error())
		return
	}
	dir := categoryDir(srvRoot, &srv, category)
	fullPath := filepath.Join(dir, fileName)
	if err := ensureWithinDir(dir, fullPath); err != nil {
		writeError(w, http.StatusBadRequest, "invalid item path")
		return
	}
	if edition == "bedrock" {
		if info, err := os.Stat(fullPath); err == nil && info.IsDir() {
			if m, mErr := parseBedrockManifest(fullPath); mErr == nil {
				_ = unregisterBedrockPackRef(activeWorldDir(srvRoot, &srv), category, m.Header.UUID)
			}
		}
		_ = os.Remove(fullPath + packMetaFileName)
	}
	if err := os.RemoveAll(fullPath); err != nil {
		writeError(w, http.StatusInternalServerError, "failed to delete item")
		return
	}
	writeJSON(w, http.StatusOK, map[string]any{"deleted": fileName})
}
