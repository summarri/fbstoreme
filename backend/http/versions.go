package http

import (
	"encoding/json"
	"fmt"
	"io"
	"net/http"
	"os"
	"path/filepath"
	"sort"
	"strconv"
	"strings"
	"time"

	"github.com/gtsteffaniak/filebrowser/backend/adapters/fs/files"
	"github.com/gtsteffaniak/filebrowser/backend/indexing"
)

const versionsDirName = ".versions"

// VersionEntry represents a single saved version of a file
type VersionEntry struct {
	ID        string    `json:"id"`        // unix timestamp string
	Timestamp time.Time `json:"timestamp"` // when the snapshot was taken
	Size      int64     `json:"size"`
}

// snapshotPath returns the directory inside .versions that holds snapshots for the given relative file path.
// e.g. relPath="/docs/readme.txt" → {sourceRoot}/.versions/docs/readme.txt/
func snapshotDir(sourceRoot, relPath string) string {
	// relPath may start with "/"
	clean := strings.TrimPrefix(filepath.ToSlash(relPath), "/")
	return filepath.Join(sourceRoot, versionsDirName, filepath.FromSlash(clean))
}

// SaveVersionSnapshot copies the current contents of absPath into the versions store.
// It is a no-op if absPath does not yet exist (new file creation).
func SaveVersionSnapshot(source, absPath string) {
	idx := indexing.GetIndex(source)
	if idx == nil {
		return
	}

	// Only version regular files, not directories
	stat, err := os.Stat(absPath)
	if err != nil || stat.IsDir() {
		return
	}

	// Don't version files inside .versions or .trash
	rel, err := filepath.Rel(idx.Path, absPath)
	if err != nil {
		return
	}
	rel = filepath.ToSlash(rel)
	if strings.HasPrefix(rel, versionsDirName+"/") || strings.HasPrefix(rel, trashDirName+"/") {
		return
	}

	dir := snapshotDir(idx.Path, rel)
	if err := os.MkdirAll(dir, 0755); err != nil {
		return
	}

	id := strconv.FormatInt(time.Now().UnixMilli(), 10)
	dst := filepath.Join(dir, id)

	src, err := os.Open(absPath)
	if err != nil {
		return
	}
	defer src.Close()

	out, err := os.Create(dst)
	if err != nil {
		return
	}
	defer out.Close()

	_, _ = io.Copy(out, src)
}

// versionsListHandler returns saved versions for a file.
// GET /api/versions?source=s&path=/foo/bar.txt
func versionsListHandler(w http.ResponseWriter, r *http.Request, d *requestContext) (int, error) {
	source := r.URL.Query().Get("source")
	path := r.URL.Query().Get("path")
	if path == "" {
		return http.StatusBadRequest, fmt.Errorf("path required")
	}

	idx := indexing.GetIndex(source)
	if idx == nil {
		return http.StatusNotFound, fmt.Errorf("source not found: %s", source)
	}

	dir := snapshotDir(idx.Path, path)
	entries, err := os.ReadDir(dir)
	if err != nil {
		if os.IsNotExist(err) {
			// No versions yet — return empty list
			w.Header().Set("Content-Type", "application/json")
			_ = json.NewEncoder(w).Encode([]VersionEntry{})
			return 0, nil
		}
		return http.StatusInternalServerError, err
	}

	versions := make([]VersionEntry, 0, len(entries))
	for _, e := range entries {
		if e.IsDir() {
			continue
		}
		ms, err := strconv.ParseInt(e.Name(), 10, 64)
		if err != nil {
			continue
		}
		info, err := e.Info()
		if err != nil {
			continue
		}
		versions = append(versions, VersionEntry{
			ID:        e.Name(),
			Timestamp: time.UnixMilli(ms).UTC(),
			Size:      info.Size(),
		})
	}
	// Sort newest first
	sort.Slice(versions, func(i, j int) bool {
		return versions[i].ID > versions[j].ID
	})

	// Keep at most 50 versions listed
	if len(versions) > 50 {
		versions = versions[:50]
	}

	w.Header().Set("Content-Type", "application/json")
	return 0, json.NewEncoder(w).Encode(versions)
}

// versionsRestoreHandler replaces the current file with a saved version.
// POST /api/versions/restore?source=s&path=/foo/bar.txt&id=<timestamp>
func versionsRestoreHandler(w http.ResponseWriter, r *http.Request, d *requestContext) (int, error) {
	if !d.user.Permissions.Modify {
		return http.StatusForbidden, fmt.Errorf("modify permission required")
	}
	source := r.URL.Query().Get("source")
	path := r.URL.Query().Get("path")
	id := r.URL.Query().Get("id")
	if path == "" || id == "" {
		return http.StatusBadRequest, fmt.Errorf("path and id required")
	}

	idx := indexing.GetIndex(source)
	if idx == nil {
		return http.StatusNotFound, fmt.Errorf("source not found: %s", source)
	}

	snapshotFile := filepath.Join(snapshotDir(idx.Path, path), id)
	if _, err := os.Stat(snapshotFile); err != nil {
		return http.StatusNotFound, fmt.Errorf("version not found: %s", id)
	}

	// Get the real path of the live file
	rel := strings.TrimPrefix(filepath.ToSlash(path), "/")
	liveFile := filepath.Join(idx.Path, filepath.FromSlash(rel))

	// Snapshot current before overwriting
	SaveVersionSnapshot(source, liveFile)

	// Copy snapshot → live file
	srcF, err := os.Open(snapshotFile)
	if err != nil {
		return http.StatusInternalServerError, err
	}
	defer srcF.Close()

	dstF, err := os.Create(liveFile)
	if err != nil {
		return http.StatusInternalServerError, err
	}
	defer dstF.Close()

	if _, err = io.Copy(dstF, srcF); err != nil {
		return http.StatusInternalServerError, err
	}

	// Refresh index
	files.RefreshIndex(source, path, false, false)

	return http.StatusOK, nil
}

// versionsDeleteHandler deletes a specific saved version.
// DELETE /api/versions?source=s&path=/foo/bar.txt&id=<timestamp>
func versionsDeleteHandler(w http.ResponseWriter, r *http.Request, d *requestContext) (int, error) {
	if !d.user.Permissions.Modify {
		return http.StatusForbidden, fmt.Errorf("modify permission required")
	}
	source := r.URL.Query().Get("source")
	path := r.URL.Query().Get("path")
	id := r.URL.Query().Get("id")
	if path == "" || id == "" {
		return http.StatusBadRequest, fmt.Errorf("path and id required")
	}

	idx := indexing.GetIndex(source)
	if idx == nil {
		return http.StatusNotFound, fmt.Errorf("source not found: %s", source)
	}

	// Safety: id must be a numeric timestamp (no path traversal)
	if _, err := strconv.ParseInt(id, 10, 64); err != nil {
		return http.StatusBadRequest, fmt.Errorf("invalid version id")
	}

	snapshotFile := filepath.Join(snapshotDir(idx.Path, path), id)
	if err := os.Remove(snapshotFile); err != nil {
		if os.IsNotExist(err) {
			return http.StatusNotFound, fmt.Errorf("version not found")
		}
		return http.StatusInternalServerError, err
	}
	return http.StatusOK, nil
}
