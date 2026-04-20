package http

import (
	"encoding/json"
	"fmt"
	"net/http"
	"os"
	"path/filepath"
	"strings"
	"time"

	"github.com/gtsteffaniak/filebrowser/backend/common/utils"
	"github.com/gtsteffaniak/filebrowser/backend/indexing"
)

const commentsDirName = ".comments"

// FileComment represents a comment on a file.
type FileComment struct {
	ID        string    `json:"id"`
	UserID    uint      `json:"userId"`
	Username  string    `json:"username"`
	Text      string    `json:"text"`
	CreatedAt time.Time `json:"createdAt"`
}

// commentsFilePath returns the sidecar file path for comments on the given file.
func commentsFilePath(sourceRoot, relPath string) string {
	// Sanitize relPath: strip leading slash
	relPath = strings.TrimPrefix(filepath.ToSlash(relPath), "/")
	return filepath.Join(sourceRoot, commentsDirName, relPath+".json")
}

// loadComments reads comments for a file from its sidecar.
func loadComments(sidecarPath string) ([]FileComment, error) {
	data, err := os.ReadFile(sidecarPath)
	if err != nil {
		if os.IsNotExist(err) {
			return []FileComment{}, nil
		}
		return nil, err
	}
	var comments []FileComment
	if err := json.Unmarshal(data, &comments); err != nil {
		return nil, err
	}
	return comments, nil
}

// saveComments writes comments to the sidecar file.
func saveComments(sidecarPath string, comments []FileComment) error {
	if err := os.MkdirAll(filepath.Dir(sidecarPath), 0755); err != nil {
		return err
	}
	data, err := json.MarshalIndent(comments, "", "  ")
	if err != nil {
		return err
	}
	return os.WriteFile(sidecarPath, data, 0644)
}

// commentsListHandler returns all comments for a file.
// @Summary List file comments
// @Description Returns all comments for the specified file.
// @Tags Comments
// @Produce json
// @Param source query string true "Source name"
// @Param path query string true "File path relative to source"
// @Success 200 {array} FileComment
// @Router /api/comments [get]
func commentsListHandler(w http.ResponseWriter, r *http.Request, d *requestContext) (int, error) {
	source := r.URL.Query().Get("source")
	path := r.URL.Query().Get("path")

	if path == "" {
		return http.StatusBadRequest, fmt.Errorf("path is required")
	}

	idx := indexing.GetIndex(source)
	if idx == nil {
		return http.StatusBadRequest, fmt.Errorf("invalid source: %s", source)
	}

	sidecarPath := commentsFilePath(idx.Path, path)
	comments, err := loadComments(sidecarPath)
	if err != nil {
		return http.StatusInternalServerError, err
	}
	return renderJSON(w, r, comments)
}

// commentsAddRequest is the body for adding a comment.
type commentsAddRequest struct {
	Source string `json:"source"`
	Path   string `json:"path"`
	Text   string `json:"text"`
}

// commentsAddHandler adds a new comment to a file.
// @Summary Add file comment
// @Description Adds a comment to the specified file.
// @Tags Comments
// @Accept json
// @Produce json
// @Param body body commentsAddRequest true "Comment body"
// @Success 201 {object} FileComment "Created comment"
// @Router /api/comments [post]
func commentsAddHandler(w http.ResponseWriter, r *http.Request, d *requestContext) (int, error) {
	var req commentsAddRequest
	if err := json.NewDecoder(r.Body).Decode(&req); err != nil {
		return http.StatusBadRequest, fmt.Errorf("invalid request body: %v", err)
	}

	if req.Text == "" {
		return http.StatusBadRequest, fmt.Errorf("comment text is required")
	}
	if req.Path == "" {
		return http.StatusBadRequest, fmt.Errorf("path is required")
	}

	idx := indexing.GetIndex(req.Source)
	if idx == nil {
		return http.StatusBadRequest, fmt.Errorf("invalid source: %s", req.Source)
	}

	sidecarPath := commentsFilePath(idx.Path, req.Path)
	comments, err := loadComments(sidecarPath)
	if err != nil {
		return http.StatusInternalServerError, err
	}

	newComment := FileComment{
		ID:        utils.InsecureRandomIdentifier(8),
		UserID:    d.user.ID,
		Username:  d.user.Username,
		Text:      req.Text,
		CreatedAt: time.Now(),
	}

	comments = append(comments, newComment)
	if err := saveComments(sidecarPath, comments); err != nil {
		return http.StatusInternalServerError, err
	}

	w.WriteHeader(http.StatusCreated)
	return renderJSON(w, r, newComment)
}

// commentsDeleteHandler removes a comment from a file.
// @Summary Delete file comment
// @Description Deletes a comment from the specified file. Users can only delete their own comments; admins can delete any.
// @Tags Comments
// @Param source query string true "Source name"
// @Param path query string true "File path relative to source"
// @Param id query string true "Comment ID to delete"
// @Success 200 "Comment deleted"
// @Router /api/comments [delete]
func commentsDeleteHandler(w http.ResponseWriter, r *http.Request, d *requestContext) (int, error) {
	source := r.URL.Query().Get("source")
	path := r.URL.Query().Get("path")
	commentID := r.URL.Query().Get("id")

	if path == "" || commentID == "" {
		return http.StatusBadRequest, fmt.Errorf("path and id are required")
	}

	idx := indexing.GetIndex(source)
	if idx == nil {
		return http.StatusBadRequest, fmt.Errorf("invalid source: %s", source)
	}

	sidecarPath := commentsFilePath(idx.Path, path)
	comments, err := loadComments(sidecarPath)
	if err != nil {
		return http.StatusInternalServerError, err
	}

	found := false
	filtered := make([]FileComment, 0, len(comments))
	for _, c := range comments {
		if c.ID == commentID {
			found = true
			// Only allow deletion if user owns comment OR is admin
			if c.UserID != d.user.ID && !d.user.Permissions.Admin {
				return http.StatusForbidden, fmt.Errorf("you can only delete your own comments")
			}
			continue // skip = delete
		}
		filtered = append(filtered, c)
	}

	if !found {
		return http.StatusNotFound, fmt.Errorf("comment not found: %s", commentID)
	}

	if err := saveComments(sidecarPath, filtered); err != nil {
		return http.StatusInternalServerError, err
	}

	return http.StatusOK, nil
}
