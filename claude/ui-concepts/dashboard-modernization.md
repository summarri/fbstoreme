# Dashboard & UI Modernization Plan

## Reference
The provided reference image (Cloudy) shows a modern cloud storage dashboard with:
- Clean white/light card-based layout
- File type breakdown cards with trend indicators
- Visual storage bar (segmented by file category)
- Upload activity chart with time-period toggles (12M / 30D / 7D)
- Storage by role stacked bar chart
- Recent uploads table

---

## Current State

| Area | Current | Problem |
|---|---|---|
| Dashboard | Basic cards + canvas chart | No recent files, no time toggle, no storage bar |
| Sidebar | Icon-only header buttons | Hard to discover, no labels |
| File cards | Shows bytes + % bar | No file count, no trend vs previous period |
| Upload chart | Fixed 6-month view | No way to change time range |
| Recent files | Missing | Not implemented |

---

## Proposed Changes (Necessary Only)

### 1. Dashboard — Enhanced Storage Cards
**Current:** Single-color card showing bytes + % bar.  
**Proposed:** Each type card adds:
- **File count** (e.g. "1,240 files") below the byte size
- **Trend badge** showing +/-% vs last month (green/red)
- Small sparkline or colored accent strip per type

**Why necessary:** Users need to know both size AND count to understand storage growth.

---

### 2. Dashboard — Storage Usage Bar (New)
**Proposed:** Horizontal segmented bar across the full width, similar to the reference:
```
[████████ Documents 120GB] [██████ Images 85GB] [██ Videos 200GB] [█ Other 50GB] [░ Unused]
```
- Each segment colored by type (blue/green/orange/purple)
- Legend below
- Shows at a glance which category dominates

**Why necessary:** Gives instant visual overview before reading numbers.  
**Backend:** Already has totalBytes + per-type bytes from `/api/dashboard`.

---

### 3. Dashboard — Upload Activity Chart Time Toggle (Enhancement)
**Current:** Fixed 6-month view.  
**Proposed:** Add toggle buttons: `12 Months | 6 Months | 30 Days | 7 Days`
- Clicking changes the chart time range
- No page reload — re-queries or filters existing data in frontend

**Backend change required:** `GET /api/dashboard?period=30d` — pass period as query param, backend returns the right window of `monthlyUploads`.

---

### 4. Dashboard — Recent Files Section (New)
**Proposed:** Table at the bottom of the dashboard showing the 10 most recently modified files:

| Name | Type | Size | Modified |
|---|---|---|---|
| report.pdf | Document | 2.4 MB | 2 hours ago |
| photo.jpg | Image | 8.1 MB | Yesterday |

**Backend change required:** New query in `dashboard.go`:
```sql
SELECT name, type, size, mod_time
FROM index_items
WHERE source = ? AND is_dir = 0
ORDER BY mod_time DESC
LIMIT 10
```

**Why necessary:** "Recent files" is the most-used pattern in every file manager. Saves navigating into folders to find what you just uploaded.

---

### 5. Sidebar — Labels Added to Navigation Icons
**Current:** Dashboard icon in the header area with tooltip only.  
**Proposed:** In the sidebar's link list, show the Dashboard link with icon + text label inline, consistent with the existing Files / Settings items.

**Why necessary:** Discovery — users don't hover to find tooltips. The dashboard link is currently hidden.

---

## What We Are NOT Adding
Items from the reference that don't apply to this app:
- "Invite Members" button — not a multi-tenant SaaS
- "Get More Storage" button — no quota system
- Storage by User Role chart — no role hierarchy beyond admin/user
- Signatures / Send and Track / File Requests — different product features
- Deleted Files with restore — filebrowser doesn't have a trash system

---

## Implementation Order (Recommended)

| Priority | Change | Effort | Files |
|---|---|---|---|
| 1 | Recent files section | Medium | `dashboard.go`, `Dashboard.vue`, `dashboard.js` |
| 2 | Storage usage bar | Low | `Dashboard.vue` only (data already available) |
| 3 | File count in type cards | Low | `dashboard.go` (add count to response), `Dashboard.vue` |
| 4 | Time toggle on chart | Medium | `dashboard.go` (period param), `Dashboard.vue` |
| 5 | Dashboard sidebar label | Low | `Links.vue` |

---

## Color Palette (Matching Current App Vars)

| Element | Light Mode | Dark Mode |
|---|---|---|
| Documents | `#2196f3` (blue) | same |
| Images | `#2ecc71` (green) | same |
| Videos | `#ff8c00` (orange) | same |
| Other | `#9b59b6` (purple) | same |
| Trend up | `#2ecc71` | same |
| Trend down | `#e74c3c` | same |
| Card bg | `var(--surfacePrimary)` | same |
| Border | `var(--divider)` | same |

All colors already defined in the existing type cards — reuse them consistently.

---

## Files That Will Change

```
frontend/src/views/Dashboard.vue          ← most changes (layout, chart toggle, recent files, storage bar)
frontend/src/api/dashboard.js             ← add period param to getDashboardStats()
backend/http/dashboard.go                 ← add fileCount per type, recentFiles query, period param
```

No router changes, no new routes, no new components needed.
