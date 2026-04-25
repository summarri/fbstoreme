package http

import (
	"encoding/json"
	"fmt"
	"net/http"
	"os"
	"path/filepath"
	"strings"
	"time"

	"github.com/gtsteffaniak/filebrowser/backend/adapters/fs/files"
	"github.com/gtsteffaniak/filebrowser/backend/indexing"
	"github.com/gtsteffaniak/go-logger/logger"
)

const trashDirName = ".trash"

// TrashItem represents a file/folder in the trash
type TrashItem struct {
	Name         string    `json:"name"`
	OriginalPath string    `json:"originalPath"` // relative to source root, starts with /
	Source       string    `json:"source"`
	IsDir        bool      `json:"isDir"`
	Size         int64     `json:"size"`
	DeletedAt    time.Time `json:"deletedAt"`
}

// trashInfoData is the sidecar JSON metadata stored alongside trashed items
type trashInfoData struct {
	OriginalPath string    `json:"originalPath"`
	Source       string    `json:"source"`
	DeletedAt    time.Time `json:"deletedAt"`
}

// userTrashRoot returns the per-user trash directory path.
// Trash lives inside the user's own scope directory: <sourceRoot>/<userScope>/.trash/
func userTrashRoot(sourcePath, userScope string) string {
	scope := strings.TrimRight(userScope, "/")
	if scope == "" {
		scope = "/"
	}
	return filepath.Join(sourcePath, filepath.FromSlash(scope), trashDirName)
}

// SoftDeleteFile moves a file/dir to the user's .trash/ directory.
// userScope is the user's scoped path within the source (e.g. "/alice").
func SoftDeleteFile(source, absPath, userScope string, isDir bool) error {
	idx := indexing.GetIndex(source)
	if idx == nil {
		return fmt.Errorf("could not get index: %v", source)
	}

	// Safety: never trash the source root
	if filepath.Clean(absPath) == filepath.Clean(idx.Path) {
		return fmt.Errorf("cannot delete source root directory")
	}

	trashRoot := userTrashRoot(idx.Path, userScope)

	// Ensure path isn't already inside .trash
	if strings.HasPrefix(filepath.Clean(absPath), filepath.Clean(trashRoot)) {
		return fmt.Errorf("path is already in trash")
	}

	// Compute relative path from the user's scope root (not source root)
	userScopeAbs := filepath.Join(idx.Path, filepath.FromSlash(strings.TrimRight(userScope, "/")))
	relPath, err := filepath.Rel(userScopeAbs, absPath)
	if err != nil {
		return fmt.Errorf("could not compute relative path: %v", err)
	}

	// Destination in user's .trash/
	trashItemPath := filepath.Join(trashRoot, relPath)
	trashInfoPath := trashItemPath + ".trashinfo"

	// Create trash dir hierarchy
	if err := os.MkdirAll(filepath.Dir(trashItemPath), 0755); err != nil {
		return fmt.Errorf("could not create trash directory: %v", err)
	}

	// If destination already exists, add timestamp suffix to avoid collision
	if _, statErr := os.Stat(trashItemPath); statErr == nil {
		ts := time.Now().Format("20060102-150405")
		ext := filepath.Ext(trashItemPath)
		base := strings.TrimSuffix(trashItemPath, ext)
		trashItemPath = fmt.Sprintf("%s_%s%s", base, ts, ext)
		trashInfoPath = trashItemPath + ".trashinfo"
	}

	// Move the file/dir to trash
	if err := os.Rename(absPath, trashItemPath); err != nil {
		return fmt.Errorf("could not move to trash: %v", err)
	}

	// Write sidecar metadata
	info := trashInfoData{
		OriginalPath: "/" + filepath.ToSlash(relPath),
		Source:       source,
		DeletedAt:    time.Now(),
	}
	data, _ := json.Marshal(info)
	if err := os.WriteFile(trashInfoPath, data, 0644); err != nil {
		logger.Warningf("Could not write .trashinfo for %s: %v", trashItemPath, err)
	}

	// Update index: remove original location
	if !idx.Config.DisableIndexing {
		indexPath := idx.MakeIndexPath(absPath, isDir)
		idx.DeleteMetadata(indexPath, isDir, isDir)
		go func() {
			if err := files.RefreshIndex(source, filepath.Dir(absPath), true, false); err != nil {
				logger.Errorf("Failed to refresh parent after soft-delete: %v", err)
			}
		}()
	}

	return nil
}

// listTrashItems walks the .trash/ directory and collects all top-level trashed items
func listTrashItems(trashRoot, source string) ([]TrashItem, error) {
	entries, err := os.ReadDir(trashRoot)
	if err != nil {
		return nil, err
	}

	var items []TrashItem
	seen := make(map[string]bool)

	for _, entry := range entries {
		name := entry.Name()
		// Skip .trashinfo files — these are metadata sidecars
		if strings.HasSuffix(name, ".trashinfo") {
			continue
		}
		if seen[name] {
			continue
		}
		seen[name] = true

		fullPath := filepath.Join(trashRoot, name)
		infoPath := fullPath + ".trashinfo"

		item := TrashItem{
			Name:   name,
			Source: source,
			IsDir:  entry.IsDir(),
		}

		// Read sidecar metadata
		if metaBytes, err := os.ReadFile(infoPath); err == nil {
			var meta trashInfoData
			if json.Unmarshal(metaBytes, &meta) == nil {
				item.OriginalPath = meta.OriginalPath
				item.DeletedAt = meta.DeletedAt
			}
		}

		// Get size
		if info, err := entry.Info(); err == nil {
			item.Size = info.Size()
		}
		if item.OriginalPath == "" {
			item.OriginalPath = "/" + filepath.ToSlash(name)
		}

		items = append(items, item)
	}
	return items, nil
}

// trashListHandler lists all items in the trash for a given source.
// @Summary List trash items
// @Description Returns all items currently in the trash for the specified source.
// @Tags Trash
// @Produce json
// @Param source query string true "Source name"
// @Success 200 {array} TrashItem "List of trash items"
// @Router /api/trash [get]
func trashListHandler(w http.ResponseWriter, r *http.Request, d *requestContext) (int, error) {
	source := r.URL.Query().Get("source")
	idx := indexing.GetIndex(source)
	if idx == nil {
		return http.StatusBadRequest, fmt.Errorf("invalid source: %s", source)
	}

	userScope, _ := d.user.GetScopeForSourceName(source)
	trashRoot := userTrashRoot(idx.Path, userScope)
	items, err := listTrashItems(trashRoot, source)
	if err != nil {
		if os.IsNotExist(err) {
			return renderJSON(w, r, []TrashItem{})
		}
		return http.StatusInternalServerError, err
	}
	if items == nil {
		items = []TrashItem{}
	}
	return renderJSON(w, r, items)
}

// trashRestoreRequest is the body for restoring a trashed item.
type trashRestoreRequest struct {
	Source string `json:"source"`
	Name   string `json:"name"` // name in .trash/ folder (as returned by list)
}

// trashRestoreHandler restores a trashed item back to its original location.
// @Summary Restore trash item
// @Description Moves a trashed item back to its original location.
// @Tags Trash
// @Accept json
// @Produce json
// @Param body body trashRestoreRequest true "Item to restore"
// @Success 200 "Item restored"
// @Router /api/trash/restore [post]
func trashRestoreHandler(w http.ResponseWriter, r *http.Request, d *requestContext) (int, error) {
	var req trashRestoreRequest
	if err := json.NewDecoder(r.Body).Decode(&req); err != nil {
		return http.StatusBadRequest, fmt.Errorf("invalid request body: %v", err)
	}

	idx := indexing.GetIndex(req.Source)
	if idx == nil {
		return http.StatusBadRequest, fmt.Errorf("invalid source: %s", req.Source)
	}

	userScope, _ := d.user.GetScopeForSourceName(req.Source)
	trashRoot := userTrashRoot(idx.Path, userScope)
	trashItemPath := filepath.Join(trashRoot, req.Name)
	trashInfoPath := trashItemPath + ".trashinfo"

	// Security: ensure the trashItemPath is actually inside this user's trashRoot
	if !strings.HasPrefix(filepath.Clean(trashItemPath), filepath.Clean(trashRoot)) {
		return http.StatusForbidden, fmt.Errorf("invalid trash item path")
	}

	if _, err := os.Stat(trashItemPath); os.IsNotExist(err) {
		return http.StatusNotFound, fmt.Errorf("item not found in trash: %s", req.Name)
	}

	// Read original path from sidecar (relative to user scope root)
	originalPath := "/" + req.Name
	if metaBytes, err := os.ReadFile(trashInfoPath); err == nil {
		var meta trashInfoData
		if json.Unmarshal(metaBytes, &meta) == nil && meta.OriginalPath != "" {
			originalPath = meta.OriginalPath
		}
	}

	// Restore destination is relative to the user's scope root
	userScopeAbs := filepath.Join(idx.Path, filepath.FromSlash(strings.TrimRight(userScope, "/")))
	relPath := strings.TrimPrefix(originalPath, "/")
	restoreDst := filepath.Join(userScopeAbs, filepath.FromSlash(relPath))

	// Ensure restore destination parent exists
	if err := os.MkdirAll(filepath.Dir(restoreDst), 0755); err != nil {
		return http.StatusInternalServerError, fmt.Errorf("could not create destination directory: %v", err)
	}

	// If destination already exists, abort
	if _, err := os.Stat(restoreDst); err == nil {
		return http.StatusConflict, fmt.Errorf("destination already exists: %s", originalPath)
	}

	if err := os.Rename(trashItemPath, restoreDst); err != nil {
		return http.StatusInternalServerError, fmt.Errorf("could not restore item: %v", err)
	}

	// Remove sidecar
	_ = os.Remove(trashInfoPath)

	// Refresh index for restored location
	isDir := false
	if info, err := os.Stat(restoreDst); err == nil {
		isDir = info.IsDir()
	}
	go func() {
		if err := files.RefreshIndex(req.Source, restoreDst, isDir, isDir); err != nil {
			logger.Errorf("Failed to refresh index after restore: %v", err)
		}
	}()

	return http.StatusOK, nil
}

// trashDeleteRequest is the body for permanently deleting a trashed item.
type trashDeleteRequest struct {
	Source string `json:"source"`
	Name   string `json:"name"` // name in .trash/ folder
}

// trashDeleteHandler permanently deletes a specific item from the trash.
// @Summary Permanently delete trash item
// @Description Permanently deletes a specific item from the trash.
// @Tags Trash
// @Accept json
// @Produce json
// @Param source query string true "Source name"
// @Param name query string true "Item name in trash"
// @Success 200 "Item permanently deleted"
// @Router /api/trash [delete]
func trashDeleteHandler(w http.ResponseWriter, r *http.Request, d *requestContext) (int, error) {
	source := r.URL.Query().Get("source")
	name := r.URL.Query().Get("name")

	idx := indexing.GetIndex(source)
	if idx == nil {
		return http.StatusBadRequest, fmt.Errorf("invalid source: %s", source)
	}

	userScope, _ := d.user.GetScopeForSourceName(source)
	trashRoot := userTrashRoot(idx.Path, userScope)
	trashItemPath := filepath.Join(trashRoot, name)
	trashInfoPath := trashItemPath + ".trashinfo"

	// Security: item must be inside this user's trash
	if !strings.HasPrefix(filepath.Clean(trashItemPath), filepath.Clean(trashRoot)) {
		return http.StatusForbidden, fmt.Errorf("invalid trash item path")
	}

	if _, err := os.Stat(trashItemPath); os.IsNotExist(err) {
		return http.StatusNotFound, fmt.Errorf("item not found in trash: %s", name)
	}

	if err := os.RemoveAll(trashItemPath); err != nil {
		return http.StatusInternalServerError, fmt.Errorf("could not delete trash item: %v", err)
	}
	_ = os.Remove(trashInfoPath)

	return http.StatusOK, nil
}

// trashEmptyHandler permanently deletes ALL items from the trash for a source.
// @Summary Empty trash
// @Description Permanently deletes all items in the trash for the specified source.
// @Tags Trash
// @Produce json
// @Param source query string true "Source name"
// @Success 200 "Trash emptied"
// @Router /api/trash/empty [delete]
func trashEmptyHandler(w http.ResponseWriter, r *http.Request, d *requestContext) (int, error) {
	source := r.URL.Query().Get("source")
	idx := indexing.GetIndex(source)
	if idx == nil {
		return http.StatusBadRequest, fmt.Errorf("invalid source: %s", source)
	}

	userScope, _ := d.user.GetScopeForSourceName(source)
	trashRoot := userTrashRoot(idx.Path, userScope)

	// Remove all contents but keep the .trash dir itself
	entries, err := os.ReadDir(trashRoot)
	if err != nil {
		if os.IsNotExist(err) {
			return http.StatusOK, nil
		}
		return http.StatusInternalServerError, err
	}

	for _, entry := range entries {
		if err := os.RemoveAll(filepath.Join(trashRoot, entry.Name())); err != nil {
			logger.Errorf("Failed to remove trash item %s: %v", entry.Name(), err)
		}
	}

	return http.StatusOK, nil
}
