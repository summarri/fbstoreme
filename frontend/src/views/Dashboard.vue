<template>
  <div class="db-wrap" :class="{ dark: isDarkMode }">

    <!-- ── Top bar ── -->
    <div class="db-topbar">
      <h1 class="db-title">
        <i class="material-symbols-outlined">dashboard</i>
        Dashboard
      </h1>
      <span class="db-date">{{ todayLabel }}</span>
    </div>

    <!-- ── Loading ── -->
    <div v-if="loading" class="db-state">
      <div class="db-spinner"></div>
      <span>Loading…</span>
    </div>

    <!-- ── Error ── -->
    <div v-else-if="error" class="db-state db-error">
      <i class="material-symbols-outlined">error</i>
      <span>{{ error }}</span>
    </div>

    <!-- ── Content ── -->
    <template v-else>

      <!-- 1. Type cards -->
      <div class="db-cards">
        <div class="db-card db-card--doc">
          <div class="dbc-header">
            <div class="dbc-icon"><i class="material-symbols-outlined">description</i></div>
            <span class="dbc-count">{{ formatCount(stats.documentsCount) }} files</span>
          </div>
          <div class="dbc-bytes">{{ formatBytes(stats.documentsBytes) }}</div>
          <div class="dbc-label">Documents</div>
          <div class="dbc-bar-wrap"><div class="dbc-bar" :style="{ width: pct(stats.documentsBytes) + '%' }"></div></div>
        </div>

        <div class="db-card db-card--img">
          <div class="dbc-header">
            <div class="dbc-icon"><i class="material-symbols-outlined">image</i></div>
            <span class="dbc-count">{{ formatCount(stats.imagesCount) }} files</span>
          </div>
          <div class="dbc-bytes">{{ formatBytes(stats.imagesBytes) }}</div>
          <div class="dbc-label">Images</div>
          <div class="dbc-bar-wrap"><div class="dbc-bar" :style="{ width: pct(stats.imagesBytes) + '%' }"></div></div>
        </div>

        <div class="db-card db-card--vid">
          <div class="dbc-header">
            <div class="dbc-icon"><i class="material-symbols-outlined">videocam</i></div>
            <span class="dbc-count">{{ formatCount(stats.videosCount) }} files</span>
          </div>
          <div class="dbc-bytes">{{ formatBytes(stats.videosBytes) }}</div>
          <div class="dbc-label">Videos</div>
          <div class="dbc-bar-wrap"><div class="dbc-bar" :style="{ width: pct(stats.videosBytes) + '%' }"></div></div>
        </div>

        <div class="db-card db-card--oth">
          <div class="dbc-header">
            <div class="dbc-icon"><i class="material-symbols-outlined">folder_zip</i></div>
            <span class="dbc-count">{{ formatCount(stats.otherCount) }} files</span>
          </div>
          <div class="dbc-bytes">{{ formatBytes(stats.otherBytes) }}</div>
          <div class="dbc-label">Other</div>
          <div class="dbc-bar-wrap"><div class="dbc-bar" :style="{ width: pct(stats.otherBytes) + '%' }"></div></div>
        </div>
      </div>

      <!-- 2. Storage breakdown bar -->
      <div class="db-section">
        <div class="db-section-head">
          <span class="db-section-title">Storage Breakdown</span>
          <span class="db-section-sub">{{ formatBytes(stats.totalBytes) }} total across {{ formatCount(stats.totalFiles) }} files</span>
        </div>
        <div class="db-seg-bar">
          <div class="db-seg db-seg--doc" :style="{ width: pct(stats.documentsBytes) + '%' }" :title="`Documents: ${formatBytes(stats.documentsBytes)}`"></div>
          <div class="db-seg db-seg--img" :style="{ width: pct(stats.imagesBytes) + '%' }" :title="`Images: ${formatBytes(stats.imagesBytes)}`"></div>
          <div class="db-seg db-seg--vid" :style="{ width: pct(stats.videosBytes) + '%' }" :title="`Videos: ${formatBytes(stats.videosBytes)}`"></div>
          <div class="db-seg db-seg--oth" :style="{ width: pct(stats.otherBytes) + '%' }" :title="`Other: ${formatBytes(stats.otherBytes)}`"></div>
        </div>
        <div class="db-seg-legend">
          <div class="db-legend-item"><span class="db-legend-dot db-legend-dot--doc"></span>Documents — {{ formatBytes(stats.documentsBytes) }}</div>
          <div class="db-legend-item"><span class="db-legend-dot db-legend-dot--img"></span>Images — {{ formatBytes(stats.imagesBytes) }}</div>
          <div class="db-legend-item"><span class="db-legend-dot db-legend-dot--vid"></span>Videos — {{ formatBytes(stats.videosBytes) }}</div>
          <div class="db-legend-item"><span class="db-legend-dot db-legend-dot--oth"></span>Other — {{ formatBytes(stats.otherBytes) }}</div>
        </div>
      </div>

      <!-- 3. Chart + mini stats -->
      <div class="db-charts-row">

        <!-- Upload activity -->
        <div class="db-section db-chart-card">
          <div class="db-section-head">
            <span class="db-section-title">Upload Activity</span>
            <div class="db-period-btns">
              <button v-for="p in periods" :key="p.value"
                class="db-period-btn" :class="{ active: activePeriod === p.value }"
                @click="changePeriod(p.value)">{{ p.label }}</button>
            </div>
          </div>
          <div class="db-chart-area">
            <canvas ref="chartCanvas"></canvas>
            <div class="db-x-labels">
              <span v-for="b in stats.uploadActivity" :key="b.label">{{ b.label }}</span>
            </div>
          </div>
        </div>

        <!-- Mini stats -->
        <div class="db-mini-col">
          <div class="db-mini-stat">
            <div class="db-mini-icon db-mini-icon--doc"><i class="material-symbols-outlined">draft</i></div>
            <div>
              <div class="db-mini-val">{{ formatCount(stats.totalFiles) }}</div>
              <div class="db-mini-lbl">Total files indexed</div>
            </div>
          </div>
          <div class="db-mini-stat">
            <div class="db-mini-icon db-mini-icon--img"><i class="material-symbols-outlined">avg_pace</i></div>
            <div>
              <div class="db-mini-val">{{ formatBytes(stats.avgFileSize) }}</div>
              <div class="db-mini-lbl">Average file size</div>
            </div>
          </div>
          <div class="db-mini-stat">
            <div class="db-mini-icon db-mini-icon--vid"><i class="material-symbols-outlined">image</i></div>
            <div>
              <div class="db-mini-val">{{ formatCount(stats.imagesCount) }}</div>
              <div class="db-mini-lbl">Images stored</div>
            </div>
          </div>
          <div class="db-mini-stat">
            <div class="db-mini-icon db-mini-icon--oth"><i class="material-symbols-outlined">videocam</i></div>
            <div>
              <div class="db-mini-val">{{ formatCount(stats.videosCount) }}</div>
              <div class="db-mini-lbl">Videos stored</div>
            </div>
          </div>
        </div>
      </div>

      <!-- 4. Recent files -->
      <div class="db-section" v-if="stats.recentFiles && stats.recentFiles.length">
        <div class="db-section-head">
          <span class="db-section-title">Recent Files</span>
        </div>
        <table class="db-table">
          <thead>
            <tr>
              <th>Name</th>
              <th>Type</th>
              <th>Size</th>
              <th>Modified</th>
            </tr>
          </thead>
          <tbody>
            <tr v-for="f in stats.recentFiles" :key="f.path" class="db-row-link" @click="openFile(f)">
              <td>
                <div class="db-file-cell">
                  <div class="db-file-icon" :class="`db-file-icon--${f.type}`">
                    <i class="material-symbols-outlined">{{ fileIcon(f.type) }}</i>
                  </div>
                  <div>
                    <div class="db-file-name">{{ f.name }}</div>
                    <div class="db-file-path">{{ f.path }}</div>
                  </div>
                </div>
              </td>
              <td><span class="db-type-badge" :class="`db-type-badge--${f.type}`">{{ capitalize(f.type) }}</span></td>
              <td class="db-size">{{ formatBytes(f.size) }}</td>
              <td class="db-time">{{ relativeTime(f.modTime) }}</td>
            </tr>
          </tbody>
        </table>
      </div>

    </template>
  </div>
</template>

<script>
import { dashboardApi } from '@/api'
import { getters, state } from '@/store'
import { goToItem } from '@/utils/url'

export default {
  name: 'Dashboard',
  data() {
    return {
      loading: true,
      error: null,
      activePeriod: '6m',
      periods: [
        { value: '7d',  label: '7 Days' },
        { value: '30d', label: '30 Days' },
        { value: '6m',  label: '6 Months' },
        { value: '12m', label: '12 Months' },
      ],
      stats: {
        documentsBytes: 0, documentsCount: 0,
        imagesBytes: 0,    imagesCount: 0,
        videosBytes: 0,    videosCount: 0,
        otherBytes: 0,     otherCount: 0,
        totalBytes: 0,     totalFiles: 0,
        avgFileSize: 0,
        uploadActivity: [],
        recentFiles: [],
      },
    }
  },
  computed: {
    isDarkMode() { return getters.isDarkMode() },
    todayLabel() {
      return new Date().toLocaleDateString(undefined, { year: 'numeric', month: 'long', day: 'numeric' })
    },
  },
  async mounted() {
    await this.loadStats()
  },
  methods: {
    async loadStats() {
      this.loading = true
      this.error = null
      try {
        this.stats = await dashboardApi.getDashboardStats(this.activePeriod)
      } catch (e) {
        this.error = e.message || 'Failed to load dashboard data'
      } finally {
        this.loading = false
        this.$nextTick(() => this.drawChart())
      }
    },
    async changePeriod(period) {
      this.activePeriod = period
      await this.loadStats()
    },

    /* ── formatting ── */
    formatBytes(bytes) {
      if (!bytes || bytes === 0) return '0 B'
      const units = ['B', 'KB', 'MB', 'GB', 'TB']
      const i = Math.floor(Math.log(bytes) / Math.log(1024))
      return (bytes / Math.pow(1024, i)).toFixed(i === 0 ? 0 : 1) + ' ' + units[i]
    },
    formatCount(n) {
      if (!n) return '0'
      return n.toLocaleString()
    },
    pct(bytes) {
      if (!this.stats.totalBytes) return 0
      return Math.min(100, (bytes / this.stats.totalBytes) * 100)
    },
    capitalize(s) {
      return s ? s.charAt(0).toUpperCase() + s.slice(1) : ''
    },
    fileIcon(type) {
      const map = { document: 'description', image: 'image', video: 'videocam', other: 'folder_zip' }
      return map[type] || 'insert_drive_file'
    },
    openFile(f) {
      // f.path is the full path from the index, e.g. "/source/dir/file.ext"
      // Extract source (first segment) and the rest as path
      const parts = f.path.replace(/^\//, '').split('/')
      const source = parts[0]
      const filePath = '/' + parts.slice(1).join('/')
      goToItem(source, filePath, {})
    },
    relativeTime(unix) {
      if (!unix) return '—'
      const diff = Math.floor(Date.now() / 1000) - unix
      if (diff < 60)         return 'Just now'
      if (diff < 3600)       return `${Math.floor(diff / 60)}m ago`
      if (diff < 86400)      return `${Math.floor(diff / 3600)}h ago`
      if (diff < 86400 * 7)  return `${Math.floor(diff / 86400)}d ago`
      return new Date(unix * 1000).toLocaleDateString(undefined, { month: 'short', day: 'numeric' })
    },

    /* ── chart ── */
    drawChart() {
      const canvas = this.$refs.chartCanvas
      if (!canvas) return
      const data = this.stats.uploadActivity || []
      if (!data.length) return

      const dpr   = window.devicePixelRatio || 1
      const cssW  = canvas.parentElement.clientWidth
      const cssH  = 180
      canvas.width  = cssW * dpr
      canvas.height = cssH * dpr
      canvas.style.width  = cssW + 'px'
      canvas.style.height = cssH + 'px'

      const ctx = canvas.getContext('2d')
      ctx.scale(dpr, dpr)
      ctx.clearRect(0, 0, cssW, cssH)

      const dark   = this.isDarkMode
      const pad    = { top: 18, right: 16, bottom: 8, left: 60 }
      const w      = cssW - pad.left - pad.right
      const h      = cssH - pad.top - pad.bottom
      const maxVal = Math.max(...data.map(d => d.bytes), 1)

      const gridCol  = dark ? 'rgba(255,255,255,0.06)' : 'rgba(0,0,0,0.06)'
      const labelCol = dark ? 'rgba(255,255,255,0.35)' : 'rgba(0,0,0,0.4)'
      const lineCol  = dark ? '#6366f1' : '#3b82f6'

      // Grid lines + y-axis labels
      ctx.strokeStyle = gridCol
      ctx.lineWidth = 1
      for (let i = 0; i <= 4; i++) {
        const y = pad.top + (i / 4) * h
        ctx.beginPath(); ctx.moveTo(pad.left, y); ctx.lineTo(pad.left + w, y); ctx.stroke()
        ctx.fillStyle = labelCol
        ctx.font = '10px system-ui, sans-serif'
        ctx.textAlign = 'right'
        ctx.fillText(this.formatBytes(maxVal * (1 - i / 4)), pad.left - 6, y + 3.5)
      }

      const pts = data.map((d, i) => ({
        x: pad.left + (data.length > 1 ? (i / (data.length - 1)) * w : w / 2),
        y: pad.top + h - (d.bytes / maxVal) * h,
      }))

      // Gradient fill
      const grad = ctx.createLinearGradient(0, pad.top, 0, pad.top + h)
      grad.addColorStop(0, dark ? 'rgba(99,102,241,0.35)' : 'rgba(59,130,246,0.28)')
      grad.addColorStop(1, dark ? 'rgba(99,102,241,0.02)' : 'rgba(59,130,246,0.02)')

      ctx.beginPath()
      ctx.moveTo(pts[0].x, pts[0].y)
      for (let i = 1; i < pts.length; i++) {
        const cpx = (pts[i-1].x + pts[i].x) / 2
        ctx.bezierCurveTo(cpx, pts[i-1].y, cpx, pts[i].y, pts[i].x, pts[i].y)
      }
      ctx.lineTo(pts[pts.length-1].x, pad.top + h)
      ctx.lineTo(pts[0].x, pad.top + h)
      ctx.closePath()
      ctx.fillStyle = grad
      ctx.fill()

      // Line
      ctx.beginPath()
      ctx.moveTo(pts[0].x, pts[0].y)
      for (let i = 1; i < pts.length; i++) {
        const cpx = (pts[i-1].x + pts[i].x) / 2
        ctx.bezierCurveTo(cpx, pts[i-1].y, cpx, pts[i].y, pts[i].x, pts[i].y)
      }
      ctx.strokeStyle = lineCol
      ctx.lineWidth = 2.5
      ctx.lineJoin = 'round'
      ctx.stroke()

      // Dots
      pts.forEach(p => {
        ctx.beginPath()
        ctx.arc(p.x, p.y, 3.5, 0, Math.PI * 2)
        ctx.fillStyle = lineCol
        ctx.fill()
        ctx.strokeStyle = dark ? '#1a1d27' : '#fff'
        ctx.lineWidth = 2
        ctx.stroke()
      })
    },
  },
  watch: {
    isDarkMode() { this.$nextTick(() => this.drawChart()) },
  },
}
</script>

<style scoped>
/* ── Layout ── */
.db-wrap {
  padding: 1.5em 2em;
  width: 100%;
  max-width: min(1600px, calc(100vw - 4em));
  margin: 0 auto;
  display: flex;
  flex-direction: column;
  gap: 1.5em;
  color: var(--textPrimary);
  box-sizing: border-box;
}

/* ── Topbar ── */
.db-topbar {
  display: flex;
  align-items: center;
  justify-content: space-between;
}

.db-title {
  display: flex;
  align-items: center;
  gap: 0.4em;
  font-size: 1.5em;
  font-weight: 700;
  margin: 0;
}

.db-title .material-symbols-outlined { color: var(--primaryColor); font-size: 1em; }

.db-date {
  font-size: 0.8em;
  color: var(--textSecondary);
  background: var(--surfaceSecondary, rgba(0,0,0,0.05));
  border: 1px solid var(--divider);
  border-radius: 6px;
  padding: 0.3em 0.75em;
}

/* ── States ── */
.db-state {
  display: flex;
  flex-direction: column;
  align-items: center;
  justify-content: center;
  gap: 1em;
  padding: 4em 0;
  color: var(--textSecondary);
}
.db-error { color: var(--red, #ef4444); }
.db-spinner {
  width: 2.2em; height: 2.2em;
  border: 3px solid var(--divider);
  border-top-color: var(--primaryColor);
  border-radius: 50%;
  animation: dbSpin 0.8s linear infinite;
}
@keyframes dbSpin { to { transform: rotate(360deg); } }

/* ── Type cards ── */
.db-cards {
  display: grid;
  grid-template-columns: repeat(4, 1fr);
  gap: 1em;
  min-width: 0;
}

.db-card {
  background: var(--surfacePrimary, #fff);
  border: 1px solid var(--divider);
  border-radius: 12px;
  padding: 1.2em 1.4em;
  display: flex;
  flex-direction: column;
  gap: 0.6em;
  transition: box-shadow 0.2s;
}
.db-card:hover { box-shadow: 0 4px 20px rgba(0,0,0,0.1); }

.dbc-header {
  display: flex;
  align-items: center;
  justify-content: space-between;
}

.dbc-icon {
  width: 2.4em; height: 2.4em;
  border-radius: 8px;
  display: flex; align-items: center; justify-content: center;
}
.dbc-icon .material-symbols-outlined { font-size: 1.2em; }

.dbc-count { font-size: 0.75em; color: var(--textSecondary); }

.dbc-bytes { font-size: 1.6em; font-weight: 700; letter-spacing: -0.02em; line-height: 1; }

.dbc-label { font-size: 0.75em; font-weight: 600; text-transform: uppercase; letter-spacing: 0.06em; color: var(--textSecondary); }

.dbc-bar-wrap { height: 3px; border-radius: 99px; background: var(--divider); overflow: hidden; }
.dbc-bar { height: 100%; border-radius: 99px; transition: width 0.6s ease; }

/* card accent colors */
.db-card--doc .dbc-icon { background: rgba(59,130,246,0.12); color: #3b82f6; }
.db-card--doc .dbc-bar  { background: #3b82f6; }
.db-card--img .dbc-icon { background: rgba(34,197,94,0.12);  color: #22c55e; }
.db-card--img .dbc-bar  { background: #22c55e; }
.db-card--vid .dbc-icon { background: rgba(249,115,22,0.12); color: #f97316; }
.db-card--vid .dbc-bar  { background: #f97316; }
.db-card--oth .dbc-icon { background: rgba(168,85,247,0.12); color: #a855f7; }
.db-card--oth .dbc-bar  { background: #a855f7; }

/* ── Section card ── */
.db-section {
  background: var(--surfacePrimary, #fff);
  border: 1px solid var(--divider);
  border-radius: 12px;
  padding: 1.2em 1.4em;
}

.db-section-head {
  display: flex;
  align-items: center;
  justify-content: space-between;
  margin-bottom: 1em;
  flex-wrap: wrap;
  gap: 0.5em;
}

.db-section-title { font-size: 0.9em; font-weight: 600; }
.db-section-sub   { font-size: 0.78em; color: var(--textSecondary); }

/* ── Segmented bar ── */
.db-seg-bar {
  display: flex;
  height: 10px;
  border-radius: 99px;
  overflow: hidden;
  gap: 2px;
  margin-bottom: 0.9em;
  background: var(--divider);
}

.db-seg { border-radius: 99px; min-width: 2px; }
.db-seg--doc { background: #3b82f6; }
.db-seg--img { background: #22c55e; }
.db-seg--vid { background: #f97316; }
.db-seg--oth { background: #a855f7; }

.db-seg-legend {
  display: flex;
  gap: 1.4em;
  flex-wrap: wrap;
}

.db-legend-item {
  display: flex;
  align-items: center;
  gap: 0.45em;
  font-size: 0.78em;
  color: var(--textSecondary);
}

.db-legend-dot {
  width: 8px; height: 8px;
  border-radius: 50%;
  flex-shrink: 0;
}
.db-legend-dot--doc { background: #3b82f6; }
.db-legend-dot--img { background: #22c55e; }
.db-legend-dot--vid { background: #f97316; }
.db-legend-dot--oth { background: #a855f7; }

/* ── Charts row ── */
.db-charts-row {
  display: grid;
  grid-template-columns: 1fr 260px;
  gap: 1em;
  min-width: 0;
}

.db-chart-card { margin: 0; }

.db-period-btns { display: flex; gap: 4px; }

.db-period-btn {
  font-size: 0.78em;
  font-weight: 500;
  padding: 0.3em 0.7em;
  border-radius: 6px;
  border: 1px solid var(--divider);
  background: transparent;
  color: var(--textSecondary);
  cursor: pointer;
  font-family: inherit;
  transition: all 0.15s;
}
.db-period-btn:hover { background: var(--surfaceSecondary, rgba(0,0,0,0.05)); color: var(--textPrimary); }
.db-period-btn.active { background: var(--primaryColor); border-color: var(--primaryColor); color: #fff; }

.db-chart-area { position: relative; }
canvas { display: block; width: 100%; }

.db-x-labels {
  display: flex;
  justify-content: space-between;
  padding: 0.4em 0 0;
  font-size: 0.72em;
  color: var(--textSecondary);
}

/* ── Mini stats ── */
.db-mini-col {
  display: flex;
  flex-direction: column;
  gap: 0.75em;
}

.db-mini-stat {
  background: var(--surfacePrimary, #fff);
  border: 1px solid var(--divider);
  border-radius: 12px;
  padding: 0.9em 1.1em;
  display: flex;
  align-items: center;
  gap: 0.85em;
  flex: 1;
}

.db-mini-icon {
  width: 2.4em; height: 2.4em;
  border-radius: 8px;
  display: flex; align-items: center; justify-content: center;
  flex-shrink: 0;
}
.db-mini-icon .material-symbols-outlined { font-size: 1.2em; }

.db-mini-icon--doc { background: rgba(59,130,246,0.12); color: #3b82f6; }
.db-mini-icon--img { background: rgba(34,197,94,0.12);  color: #22c55e; }
.db-mini-icon--vid { background: rgba(249,115,22,0.12); color: #f97316; }
.db-mini-icon--oth { background: rgba(168,85,247,0.12); color: #a855f7; }

.db-mini-val { font-size: 1.15em; font-weight: 700; letter-spacing: -0.02em; }
.db-mini-lbl { font-size: 0.75em; color: var(--textSecondary); margin-top: 1px; }

/* ── Recent files table ── */
.db-table {
  width: 100%;
  border-collapse: collapse;
}

.db-table thead th {
  font-size: 0.72em;
  font-weight: 600;
  text-transform: uppercase;
  letter-spacing: 0.07em;
  color: var(--textSecondary);
  text-align: left;
  padding: 0 0.9em 0.7em;
  border-bottom: 1px solid var(--divider);
}

.db-table tbody tr {
  border-bottom: 1px solid var(--divider);
  transition: background 0.12s;
  cursor: default;
}

.db-row-link {
  cursor: pointer;
}
.db-row-link:hover .db-file-name {
  color: var(--primaryColor);
  text-decoration: underline;
}
.db-table tbody tr:last-child { border-bottom: none; }
.db-table tbody tr:hover { background: var(--surfaceSecondary, rgba(0,0,0,0.03)); }
.db-table tbody td { padding: 0.75em 0.9em; font-size: 0.85em; }

.db-file-cell { display: flex; align-items: center; gap: 0.75em; }

.db-file-icon {
  width: 2.2em; height: 2.2em;
  border-radius: 7px;
  display: flex; align-items: center; justify-content: center;
  flex-shrink: 0;
}
.db-file-icon .material-symbols-outlined { font-size: 1em; }

.db-file-icon--document { background: rgba(59,130,246,0.12); color: #3b82f6; }
.db-file-icon--image    { background: rgba(34,197,94,0.12);  color: #22c55e; }
.db-file-icon--video    { background: rgba(249,115,22,0.12); color: #f97316; }
.db-file-icon--other    { background: rgba(168,85,247,0.12); color: #a855f7; }

.db-file-name { font-weight: 500; }
.db-file-path { font-size: 0.8em; color: var(--textSecondary); white-space: nowrap; overflow: hidden; text-overflow: ellipsis; max-width: 260px; }

.db-type-badge {
  font-size: 0.78em; font-weight: 600;
  padding: 0.2em 0.55em;
  border-radius: 5px;
  white-space: nowrap;
}
.db-type-badge--document { background: rgba(59,130,246,0.12); color: #3b82f6; }
.db-type-badge--image    { background: rgba(34,197,94,0.12);  color: #22c55e; }
.db-type-badge--video    { background: rgba(249,115,22,0.12); color: #f97316; }
.db-type-badge--other    { background: rgba(168,85,247,0.12); color: #a855f7; }

.db-size { color: var(--textSecondary); font-variant-numeric: tabular-nums; white-space: nowrap; }
.db-time { color: var(--textSecondary); font-size: 0.9em; white-space: nowrap; }

/* ── Responsive ── */
@media (max-width: 1100px) {
  .db-charts-row { grid-template-columns: 1fr 220px; }
}

@media (max-width: 900px) {
  .db-cards { grid-template-columns: repeat(2, 1fr); }
  .db-charts-row { grid-template-columns: 1fr; }
  .db-mini-col { flex-direction: row; flex-wrap: wrap; }
  .db-mini-stat { flex: 1 1 45%; }
}

@media (max-width: 560px) {
  .db-wrap { padding: 0.75em; }
  .db-cards { grid-template-columns: 1fr 1fr; }
  .db-charts-row { grid-template-columns: 1fr; }
}
</style>
