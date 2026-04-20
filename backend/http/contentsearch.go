package http

import (
	"bufio"
	"io"
	"net/http"
	"os"
	"path/filepath"
	"strings"

	"github.com/gtsteffaniak/filebrowser/backend/common/utils"
	"github.com/gtsteffaniak/filebrowser/backend/indexing"
)

// ContentSearchResult is returned for each file whose content matches the query.
type ContentSearchResult struct {
	Path    string `json:"path"`    // relative to user scope, starts with /
	Source  string `json:"source"`
	Type    string `json:"type"`    // always "text"
	Size    int64  `json:"size"`
	Snippet string `json:"snippet"` // a short excerpt around the match
}

// textExtensions lists extensions we consider searchable text files.
var textExtensions = map[string]bool{
	".txt": true, ".md": true, ".markdown": true,
	".csv": true, ".tsv": true, ".json": true, ".xml": true,
	".yaml": true, ".yml": true, ".toml": true, ".ini": true, ".cfg": true,
	".conf": true, ".env": true, ".sh": true, ".bash": true, ".zsh": true,
	".py": true, ".js": true, ".ts": true, ".jsx": true, ".tsx": true,
	".go": true, ".rs": true, ".java": true, ".c": true, ".cpp": true,
	".h": true, ".cs": true, ".php": true, ".rb": true, ".swift": true,
	".kt": true, ".scala": true, ".lua": true, ".r": true, ".sql": true,
	".html": true, ".htm": true, ".css": true, ".scss": true, ".less": true,
	".vue": true, ".svelte": true, ".log": true,
}

const (
	maxFileSize    = 2 * 1024 * 1024 // 2 MB per file
	maxResults     = 50
	snippetContext = 60 // chars before/after match for the snippet
)

// contentSearchHandler searches file contents for a query string.
// GET /api/tools/content-search?source=s&query=term&scope=/path
func contentSearchHandler(w http.ResponseWriter, r *http.Request, d *requestContext) (int, error) {
	source := r.URL.Query().Get("source")
	query := r.URL.Query().Get("query")
	scope := r.URL.Query().Get("scope")

	if query == "" {
		return http.StatusBadRequest, nil
	}

	idx := indexing.GetIndex(source)
	if idx == nil {
		return http.StatusNotFound, nil
	}

	// Build the absolute search root
	userScope, err := d.user.GetScopeForSourceName(source)
	if err != nil {
		return http.StatusForbidden, err
	}

	cleanScope, err := utils.SanitizeUserPath(scope)
	if err != nil {
		cleanScope = "/"
	}

	searchRoot := filepath.Join(idx.Path, filepath.FromSlash(
		strings.TrimPrefix(utils.JoinPathAsUnix(userScope, cleanScope), "/"),
	))

	queryLower := strings.ToLower(query)
	var results []ContentSearchResult

	// Walk the search root
	_ = filepath.Walk(searchRoot, func(absPath string, info os.FileInfo, err error) error {
		if err != nil || info == nil {
			return nil
		}
		if len(results) >= maxResults {
			return filepath.SkipAll
		}

		name := info.Name()

		// Skip hidden dirs and special dirs
		if info.IsDir() {
			if strings.HasPrefix(name, ".") {
				return filepath.SkipDir
			}
			return nil
		}

		// Skip large files and non-text files
		if info.Size() > maxFileSize {
			return nil
		}
		ext := strings.ToLower(filepath.Ext(name))
		if !textExtensions[ext] {
			return nil
		}

		// Check access control
		relFromIdx, relErr := filepath.Rel(idx.Path, absPath)
		if relErr != nil {
			return nil
		}
		relUnix := "/" + filepath.ToSlash(relFromIdx)
		if store.Access != nil && !store.Access.Permitted(idx.Path, relUnix, d.user.Username) {
			return nil
		}

		snippet, found := searchFileContent(absPath, queryLower)
		if !found {
			return nil
		}

		// Return path relative to userScope
		userScopeAbs := filepath.Join(idx.Path, filepath.FromSlash(strings.TrimPrefix(userScope, "/")))
		relToUser, _ := filepath.Rel(userScopeAbs, absPath)
		relToUserUnix := "/" + filepath.ToSlash(relToUser)

		results = append(results, ContentSearchResult{
			Path:    relToUserUnix,
			Source:  source,
			Type:    "text",
			Size:    info.Size(),
			Snippet: snippet,
		})
		return nil
	})

	return renderJSON(w, r, results)
}

// searchFileContent reads absPath line-by-line and returns a snippet if queryLower is found.
func searchFileContent(absPath, queryLower string) (string, bool) {
	f, err := os.Open(absPath)
	if err != nil {
		return "", false
	}
	defer f.Close()

	lr := io.LimitReader(f, maxFileSize)
	scanner := bufio.NewScanner(lr)
	for scanner.Scan() {
		line := scanner.Text()
		if strings.Contains(strings.ToLower(line), queryLower) {
			return buildSnippet(line, queryLower), true
		}
	}
	return "", false
}

// buildSnippet returns a trimmed excerpt of the matching line centred on the match.
func buildSnippet(line, queryLower string) string {
	lower := strings.ToLower(line)
	idx := strings.Index(lower, queryLower)
	if idx < 0 {
		return strings.TrimSpace(line[:minTwo(len(line), snippetContext*2)])
	}
	start := idx - snippetContext
	if start < 0 {
		start = 0
	}
	end := idx + len(queryLower) + snippetContext
	if end > len(line) {
		end = len(line)
	}
	snippet := strings.TrimSpace(line[start:end])
	if start > 0 {
		snippet = "…" + snippet
	}
	if end < len(line) {
		snippet = snippet + "…"
	}
	return snippet
}

func minTwo(a, b int) int {
	if a < b {
		return a
	}
	return b
}

