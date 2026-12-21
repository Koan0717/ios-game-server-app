package runtime

import (
	"archive/tar"
	"compress/gzip"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"io/fs"
	"os"
	"path/filepath"
	"regexp"
	"strings"
	"time"

	"github.com/google/uuid"

	"github.com/koan0717/ios-game-server-app/backend/internal/models"
)

var safeIDRe = regexp.MustCompile(`^[a-zA-Z0-9_-]+$`)

func validateSafeID(id string) error {
	if id == "" || !safeIDRe.MatchString(id) {
		return fmt.Errorf("invalid identifier: %q", id)
	}
	return nil
}

func serverDataDir(dataDir, serverID string) (string, error) {
	if err := validateSafeID(serverID); err != nil {
		return "", err
	}
	return filepath.Join(dataDir, "servers", serverID), nil
}

func serverBackupDir(dataDir, serverID string) (string, error) {
	if err := validateSafeID(serverID); err != nil {
		return "", err
	}
	return filepath.Join(dataDir, "backups", serverID), nil
}

// ensureServerSeedFiles guarantees the server data directory exists and holds
// basic metadata/config files so backups are meaningful even before first container write.
func ensureServerSeedFiles(dir string, srv *models.GameServer) error {
	if err := os.MkdirAll(dir, 0o755); err != nil {
		return fmt.Errorf("create server data dir: %w", err)
	}
	metaPath := filepath.Join(dir, "gameforge-meta.json")
	if _, err := os.Stat(metaPath); os.IsNotExist(err) {
		meta := map[string]any{
			"serverId":     srv.ID,
			"name":         srv.Name,
			"templateId":   srv.TemplateID,
			"dockerImage":  srv.DockerImage,
			"dockerTag":    srv.DockerTag,
			"port":         srv.Port,
			"protocol":     srv.Protocol,
			"properties":   srv.Config.Properties,
			"whitelist":    srv.Config.Whitelist,
			"snapshotTime": time.Now().UTC().Format(time.RFC3339),
		}
		b, _ := json.MarshalIndent(meta, "", "  ")
		_ = os.WriteFile(metaPath, b, 0o644)
	}

	if len(srv.Config.Properties) > 0 {
		propsPath := filepath.Join(dir, "server.properties")
		if _, err := os.Stat(propsPath); os.IsNotExist(err) {
			var sb strings.Builder
			for k, v := range srv.Config.Properties {
				sb.WriteString(k)
				sb.WriteByte('=')
				sb.WriteString(v)
				sb.WriteByte('\n')
			}
			_ = os.WriteFile(propsPath, []byte(sb.String()), 0o644)
		}
	}
	return nil
}

// createTarGzBackup archives DATA_DIR/servers/{srv.ID} into DATA_DIR/backups/{srv.ID}/{backupID}.tar.gz.
func createTarGzBackup(dataDir string, srv *models.GameServer, label string) (models.BackupRecord, error) {
	srcDir, err := serverDataDir(dataDir, srv.ID)
	if err != nil {
		return models.BackupRecord{}, err
	}
	if err := ensureServerSeedFiles(srcDir, srv); err != nil {
		return models.BackupRecord{}, err
	}

	bkpDir, err := serverBackupDir(dataDir, srv.ID)
	if err != nil {
		return models.BackupRecord{}, err
	}
	if err := os.MkdirAll(bkpDir, 0o755); err != nil {
		return models.BackupRecord{}, fmt.Errorf("create backup dir: %w", err)
	}

	backupID := "bkp_" + uuid.NewString()[:8]
	if strings.TrimSpace(label) == "" {
		label = fmt.Sprintf("backup-%s", time.Now().UTC().Format("20060102-150405"))
	}
	archivePath := filepath.Join(bkpDir, backupID+".tar.gz")

	outFile, err := os.Create(archivePath)
	if err != nil {
		return models.BackupRecord{}, fmt.Errorf("create backup archive: %w", err)
	}
	gzw := gzip.NewWriter(outFile)
	tw := tar.NewWriter(gzw)

	walkErr := filepath.WalkDir(srcDir, func(path string, d fs.DirEntry, err error) error {
		if err != nil {
			return err
		}
		rel, err := filepath.Rel(srcDir, path)
		if err != nil {
			return err
		}
		if rel == "." {
			return nil
		}
		info, err := d.Info()
		if err != nil {
			return err
		}
		// Skip special files/symlinks for portable archives.
		if info.Mode()&os.ModeSymlink != 0 {
			return nil
		}
		hdr, err := tar.FileInfoHeader(info, "")
		if err != nil {
			return err
		}
		hdr.Name = filepath.ToSlash(rel)
		if err := tw.WriteHeader(hdr); err != nil {
			return err
		}
		if !d.IsDir() {
			f, err := os.Open(path)
			if err != nil {
				return err
			}
			_, copyErr := io.Copy(tw, f)
			closeErr := f.Close()
			if copyErr != nil {
				return copyErr
			}
			if closeErr != nil {
				return closeErr
			}
		}
		return nil
	})

	twErr := tw.Close()
	gzErr := gzw.Close()
	fileErr := outFile.Close()
	if err := errors.Join(walkErr, twErr, gzErr, fileErr); err != nil {
		_ = os.Remove(archivePath)
		return models.BackupRecord{}, fmt.Errorf("archive server data: %w", err)
	}

	fi, err := os.Stat(archivePath)
	if err != nil {
		return models.BackupRecord{}, fmt.Errorf("stat backup archive: %w", err)
	}

	return models.BackupRecord{
		ID:        backupID,
		ServerID:  srv.ID,
		Label:     strings.TrimSpace(label),
		SizeBytes: fi.Size(),
		CreatedAt: time.Now().UTC(),
		FilePath:  archivePath,
	}, nil
}

// restoreTarGzBackup safely extracts a backup archive into DATA_DIR/servers/{srv.ID},
// defending against Zip/Tar Slip path traversal.
func restoreTarGzBackup(dataDir string, srv *models.GameServer, backup models.BackupRecord) error {
	destDir, err := serverDataDir(dataDir, srv.ID)
	if err != nil {
		return err
	}
	bkpDir, err := serverBackupDir(dataDir, srv.ID)
	if err != nil {
		return err
	}
	cleanArchive := filepath.Clean(backup.FilePath)
	cleanBkpDir := filepath.Clean(bkpDir) + string(os.PathSeparator)
	if !strings.HasPrefix(cleanArchive, cleanBkpDir) {
		return fmt.Errorf("backup path outside server backup directory")
	}

	f, err := os.Open(cleanArchive)
	if err != nil {
		return fmt.Errorf("open backup archive: %w", err)
	}
	defer f.Close()

	gzr, err := gzip.NewReader(f)
	if err != nil {
		return fmt.Errorf("open gzip stream: %w", err)
	}
	defer gzr.Close()

	tmpDir := destDir + ".restore.tmp"
	_ = os.RemoveAll(tmpDir)
	if err := os.MkdirAll(tmpDir, 0o755); err != nil {
		return fmt.Errorf("create temp restore dir: %w", err)
	}
	cleanTmpPrefix := filepath.Clean(tmpDir) + string(os.PathSeparator)

	tr := tar.NewReader(gzr)
	for {
		hdr, err := tr.Next()
		if err == io.EOF {
			break
		}
		if err != nil {
			_ = os.RemoveAll(tmpDir)
			return fmt.Errorf("read tar entry: %w", err)
		}

		name := filepath.Clean(filepath.FromSlash(hdr.Name))
		if filepath.IsAbs(name) || strings.HasPrefix(name, "..") {
			_ = os.RemoveAll(tmpDir)
			return fmt.Errorf("unsafe tar entry path: %q", hdr.Name)
		}
		target := filepath.Join(tmpDir, name)
		if !strings.HasPrefix(filepath.Clean(target)+string(os.PathSeparator), cleanTmpPrefix) && filepath.Clean(target) != filepath.Clean(tmpDir) {
			_ = os.RemoveAll(tmpDir)
			return fmt.Errorf("tar entry escapes restore directory: %q", hdr.Name)
		}

		switch hdr.Typeflag {
		case tar.TypeDir:
			if err := os.MkdirAll(target, 0o755); err != nil {
				_ = os.RemoveAll(tmpDir)
				return err
			}
		case tar.TypeReg, tar.TypeRegA:
			if err := os.MkdirAll(filepath.Dir(target), 0o755); err != nil {
				_ = os.RemoveAll(tmpDir)
				return err
			}
			out, err := os.OpenFile(target, os.O_CREATE|os.O_TRUNC|os.O_WRONLY, 0o644)
			if err != nil {
				_ = os.RemoveAll(tmpDir)
				return err
			}
			// Guard against unbounded decompression bombs (512 MiB cap per file).
			if _, err := io.Copy(out, io.LimitReader(tr, 512<<20)); err != nil {
				_ = out.Close()
				_ = os.RemoveAll(tmpDir)
				return err
			}
			if err := out.Close(); err != nil {
				_ = os.RemoveAll(tmpDir)
				return err
			}
		default:
			// Ignore symlinks, hardlinks, device nodes.
		}
	}

	if err := os.RemoveAll(destDir); err != nil {
		_ = os.RemoveAll(tmpDir)
		return fmt.Errorf("clear existing server dir: %w", err)
	}
	if err := os.Rename(tmpDir, destDir); err != nil {
		return fmt.Errorf("swap restored dir: %w", err)
	}
	return nil
}

// removeServerDiskData removes server files and backup archives when a server is deleted.
func removeServerDiskData(dataDir, serverID string) {
	if d, err := serverDataDir(dataDir, serverID); err == nil {
		_ = os.RemoveAll(d)
	}
	if b, err := serverBackupDir(dataDir, serverID); err == nil {
		_ = os.RemoveAll(b)
	}
}
