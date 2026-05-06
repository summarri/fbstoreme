package http

import (
	"net/http"
	"strings"
	"time"

	"github.com/gtsteffaniak/filebrowser/backend/indexing"
)

// DashboardStats holds aggregated storage statistics for the dashboard.
type DashboardStats struct {
	DocumentsBytes int64          `json:"documentsBytes"`
	DocumentsCount int64          `json:"documentsCount"`
	ImagesBytes    int64          `json:"imagesBytes"`
	ImagesCount    int64          `json:"imagesCount"`
	VideosBytes    int64          `json:"videosBytes"`
	VideosCount    int64          `json:"videosCount"`
	OtherBytes     int64          `json:"otherBytes"`
	OtherCount     int64          `json:"otherCount"`
	TotalBytes     int64          `json:"totalBytes"`
	TotalFiles     int64          `json:"totalFiles"`
	AvgFileSize    int64          `json:"avgFileSize"`
	UploadActivity []PeriodBucket `json:"uploadActivity"`
	RecentFiles    []RecentFile   `json:"recentFiles"`
}

// PeriodBucket holds aggregated bytes for a labelled time bucket.
type PeriodBucket struct {
	Label string `json:"label"`
	Bytes int64  `json:"bytes"`
}

// RecentFile holds metadata for a recently modified file.
type RecentFile struct {
	Name    string `json:"name"`
	Path    string `json:"path"`
	Type    string `json:"type"`
	Size    int64  `json:"size"`
	ModTime int64  `json:"modTime"`
}

// dashboardHandler returns storage statistics aggregated across all sources
// the authenticated user has access to.
//
// @Summary Get dashboard stats
// @Description Returns file-type breakdown, upload activity, and recent files.
// @Tags Dashboard
// @Produce json
// @Param period query string false "Time period: 7d, 30d, 6m (default), 12m"
// @Success 200 {object} DashboardStats
// @Router /api/dashboard [get]
func dashboardHandler(w http.ResponseWriter, r *http.Request, d *requestContext) (int, error) {
	period := r.URL.Query().Get("period")
	if period == "" {
		period = "6m"
	}

	sources := d.user.GetSourceNames()
	stats := DashboardStats{}

	now := time.Now()
	cutoff, buckets := periodConfig(now, period)

	indexDB := indexing.GetIndexDB()
	if indexDB == nil {
		return renderJSON(w, r, stats)
	}

	bytesMap := map[string]int64{}

	for _, source := range sources {
		scopePattern := scopePathPattern(d, source)

		// ── per-type size + count ────────────────────────────────────────────
		typeRows, err := indexDB.Query(`
			SELECT type, COUNT(*) AS cnt, SUM(size) AS total_size
			FROM index_items
			WHERE source = ? AND path LIKE ? AND is_dir = 0 AND size > 0
			GROUP BY type
		`, source, scopePattern)
		if err == nil {
			for typeRows.Next() {
				var fileType string
				var cnt, size int64
				if scanErr := typeRows.Scan(&fileType, &cnt, &size); scanErr != nil {
					continue
				}
				switch categoriseType(fileType) {
				case "image":
					stats.ImagesBytes += size
					stats.ImagesCount += cnt
				case "video":
					stats.VideosBytes += size
					stats.VideosCount += cnt
				case "document":
					stats.DocumentsBytes += size
					stats.DocumentsCount += cnt
				default:
					stats.OtherBytes += size
					stats.OtherCount += cnt
				}
				stats.TotalBytes += size
				stats.TotalFiles += cnt
			}
			typeRows.Close()
		}

		// ── upload activity (mod_time bucketed by period) ────────────────────
		actRows, err := indexDB.Query(`
			SELECT mod_time, size
			FROM index_items
			WHERE source = ? AND path LIKE ? AND is_dir = 0 AND size > 0 AND mod_time >= ?
		`, source, scopePattern, cutoff)
		if err == nil {
			for actRows.Next() {
				var modTime, size int64
				if scanErr := actRows.Scan(&modTime, &size); scanErr != nil {
					continue
				}
				key := bucketKey(time.Unix(modTime, 0), period)
				bytesMap[key] += size
			}
			actRows.Close()
		}
	}

	// Avg file size
	if stats.TotalFiles > 0 {
		stats.AvgFileSize = stats.TotalBytes / stats.TotalFiles
	}

	// Build ordered activity slice from pre-defined buckets
	for _, b := range buckets {
		stats.UploadActivity = append(stats.UploadActivity, PeriodBucket{
			Label: b.label,
			Bytes: bytesMap[b.key],
		})
	}

	// ── recent files (top 10 by mod_time across all sources) ────────────────
	recentMap := map[string]RecentFile{}
	for _, source := range sources {
		rows, err := indexDB.Query(`
			SELECT name, path, type, size, mod_time
			FROM index_items
			WHERE source = ? AND path LIKE ? AND is_dir = 0 AND size > 0
			ORDER BY mod_time DESC
			LIMIT 10
		`, source, scopePathPattern(d, source))
		if err == nil {
			for rows.Next() {
				var rf RecentFile
				if scanErr := rows.Scan(&rf.Name, &rf.Path, &rf.Type, &rf.Size, &rf.ModTime); scanErr != nil {
					continue
				}
				rf.Type = categoriseType(rf.Type)
				recentMap[rf.Path] = rf
			}
			rows.Close()
		}
	}
	// Collect, sort by ModTime descending, take top 10
	allRecent := make([]RecentFile, 0, len(recentMap))
	for _, rf := range recentMap {
		allRecent = append(allRecent, rf)
	}
	sortRecentFiles(allRecent)
	if len(allRecent) > 10 {
		allRecent = allRecent[:10]
	}
	stats.RecentFiles = allRecent

	return renderJSON(w, r, stats)
}

// bucketDef defines one time bucket's display label and map key.
type bucketDef struct {
	key   string
	label string
}

// periodConfig returns the Unix cutoff timestamp and ordered bucket definitions.
func periodConfig(now time.Time, period string) (int64, []bucketDef) {
	switch period {
	case "7d":
		cutoff := now.AddDate(0, 0, -6)
		buckets := make([]bucketDef, 7)
		for i := 0; i < 7; i++ {
			t := cutoff.AddDate(0, 0, i)
			key := t.Format("2006-01-02")
			buckets[i] = bucketDef{key: key, label: t.Format("Mon")}
		}
		return cutoff.Unix(), buckets

	case "30d":
		cutoff := now.AddDate(0, 0, -29)
		buckets := make([]bucketDef, 30)
		for i := 0; i < 30; i++ {
			t := cutoff.AddDate(0, 0, i)
			key := t.Format("2006-01-02")
			buckets[i] = bucketDef{key: key, label: t.Format("Jan 2")}
		}
		return cutoff.Unix(), buckets

	case "12m":
		cutoff := now.AddDate(0, -11, 0)
		buckets := make([]bucketDef, 12)
		for i := 0; i < 12; i++ {
			t := now.AddDate(0, -(11 - i), 0)
			key := t.Format("2006-01")
			buckets[i] = bucketDef{key: key, label: t.Format("Jan")}
		}
		return cutoff.Unix(), buckets

	default: // "6m"
		cutoff := now.AddDate(0, -5, 0)
		buckets := make([]bucketDef, 6)
		for i := 0; i < 6; i++ {
			t := now.AddDate(0, -(5 - i), 0)
			key := t.Format("2006-01")
			buckets[i] = bucketDef{key: key, label: t.Format("Jan")}
		}
		return cutoff.Unix(), buckets
	}
}

// bucketKey returns the map key for a given time and period.
func bucketKey(t time.Time, period string) string {
	if period == "7d" || period == "30d" {
		return t.Format("2006-01-02")
	}
	return t.Format("2006-01")
}

// sortRecentFiles sorts in-place by ModTime descending (simple insertion sort for ≤10 items).
func sortRecentFiles(files []RecentFile) {
	for i := 1; i < len(files); i++ {
		for j := i; j > 0 && files[j].ModTime > files[j-1].ModTime; j-- {
			files[j], files[j-1] = files[j-1], files[j]
		}
	}
}

// scopePathPattern returns the SQL LIKE pattern that restricts index queries
// to only the paths the user is allowed to see within a given source.
//
// Users with root scope ("/" or "") see all files → pattern is "%".
// Users scoped to a subdirectory (e.g. "/testuser1") → pattern is "/testuser1/%".
//
// This prevents the dashboard from aggregating files belonging to other users
// when multiple users share the same source.
func scopePathPattern(d *requestContext, sourceName string) string {
	for _, scope := range d.user.Scopes {
		if scope.Name != sourceName {
			continue
		}
		trimmed := strings.Trim(scope.Scope, "/")
		if trimmed == "" {
			return "%" // root scope — no restriction
		}
		return "/" + trimmed + "/%" // e.g. "/testuser1/%"
	}
	return "%" // source not in user scopes — default: no restriction
}

// categoriseType maps a MIME type string to a broad category.
func categoriseType(mimeType string) string {
	if len(mimeType) >= 6 {
		switch mimeType[:6] {
		case "image/":
			return "image"
		case "video/":
			return "video"
		}
	}
	switch mimeType {
	case "application/pdf",
		"application/msword",
		"application/vnd.openxmlformats-officedocument.wordprocessingml.document",
		"application/vnd.ms-excel",
		"application/vnd.openxmlformats-officedocument.spreadsheetml.sheet",
		"application/vnd.ms-powerpoint",
		"application/vnd.openxmlformats-officedocument.presentationml.presentation",
		"application/rtf",
		"text/plain",
		"text/markdown":
		return "document"
	}
	if len(mimeType) >= 5 && mimeType[:5] == "text/" {
		return "document"
	}
	return "other"
}
