<template>
  <teleport to="body">
    <div v-if="visible" class="versions-overlay" @click.self="close">
      <div class="versions-panel" :class="{ dark: isDarkMode }">
        <!-- Header -->
        <div class="versions-header">
          <span class="versions-title">
            <i class="material-icons">history</i>
            Version History
          </span>
          <span class="versions-file-name" :title="filePath">{{ fileName }}</span>
          <button class="versions-close" @click="close">
            <i class="material-icons">close</i>
          </button>
        </div>

        <!-- Loading -->
        <div v-if="loading" class="versions-loading">
          <div class="vd-spinner"></div>
          <span>Loading…</span>
        </div>

        <!-- Empty state -->
        <div v-else-if="versions.length === 0" class="versions-empty">
          <i class="material-icons">history_toggle_off</i>
          <p>No saved versions yet.</p>
          <p class="versions-hint-text">Versions are created automatically each time you overwrite a file.</p>
        </div>

        <!-- Version list -->
        <div v-else class="versions-list">
          <div
            v-for="v in versions"
            :key="v.id"
            class="version-item"
            :class="{ 'version-item--restoring': restoringId === v.id }"
          >
            <div class="version-icon">
              <i class="material-icons">description</i>
            </div>
            <div class="version-info">
              <span class="version-time">{{ relTime(v.timestamp) }}</span>
              <span class="version-size">{{ humanSize(v.size) }}</span>
            </div>
            <div class="version-actions">
              <button
                class="version-btn version-btn--restore"
                :disabled="restoringId !== null"
                @click="restore(v)"
                title="Restore this version"
              >
                <i class="material-icons">restore</i>
                Restore
              </button>
              <button
                class="version-btn version-btn--delete"
                :disabled="restoringId !== null"
                @click="remove(v)"
                title="Delete this version"
              >
                <i class="material-icons">delete_outline</i>
              </button>
            </div>
          </div>
        </div>

        <!-- Footer note -->
        <div v-if="versions.length > 0" class="versions-footer">
          Showing up to 50 most recent versions
        </div>
      </div>
    </div>
  </teleport>
</template>

<script>
import { getters } from '@/store'
import { listVersions, restoreVersion, deleteVersion } from '@/api/versions'
import { notify } from '@/notify'

export default {
  name: 'VersionsDrawer',

  props: {
    visible: { type: Boolean, default: false },
    source: { type: String, default: '' },
    filePath: { type: String, default: '' },
  },

  emits: ['close'],

  data() {
    return {
      versions: [],
      loading: false,
      restoringId: null,
    }
  },

  computed: {
    isDarkMode() {
      return getters.isDarkMode()
    },
    fileName() {
      if (!this.filePath) return ''
      const parts = this.filePath.split('/')
      return parts[parts.length - 1] || this.filePath
    },
  },

  watch: {
    visible(val) {
      if (val) this.load()
    },
    filePath() {
      if (this.visible) this.load()
    },
  },

  methods: {
    async load() {
      if (!this.source || !this.filePath) return
      this.loading = true
      this.versions = []
      try {
        this.versions = await listVersions(this.source, this.filePath)
      } catch (err) {
        notify.showError(err.message || 'Failed to load versions')
      } finally {
        this.loading = false
      }
    },

    async restore(v) {
      if (!confirm(`Restore the version from ${this.relTime(v.timestamp)}?\n\nThe current file will be saved as a new version before restoring.`)) return
      this.restoringId = v.id
      try {
        await restoreVersion(this.source, this.filePath, v.id)
        notify.showSuccess('Version restored successfully')
        await this.load()
      } catch (err) {
        notify.showError(err.message || 'Failed to restore version')
      } finally {
        this.restoringId = null
      }
    },

    async remove(v) {
      if (!confirm(`Delete the version from ${this.relTime(v.timestamp)}?`)) return
      try {
        await deleteVersion(this.source, this.filePath, v.id)
        this.versions = this.versions.filter(x => x.id !== v.id)
      } catch (err) {
        notify.showError(err.message || 'Failed to delete version')
      }
    },

    close() {
      this.$emit('close')
    },

    relTime(iso) {
      if (!iso) return ''
      const diff = Math.floor((Date.now() - new Date(iso).getTime()) / 1000)
      if (diff < 60) return 'Just now'
      if (diff < 3600) return `${Math.floor(diff / 60)}m ago`
      if (diff < 86400) return `${Math.floor(diff / 3600)}h ago`
      if (diff < 604800) return `${Math.floor(diff / 86400)}d ago`
      return new Date(iso).toLocaleString()
    },

    humanSize(bytes) {
      if (bytes === 0) return '0 B'
      const units = ['B', 'KB', 'MB', 'GB']
      const i = Math.floor(Math.log(bytes) / Math.log(1024))
      return `${(bytes / Math.pow(1024, i)).toFixed(1)} ${units[i]}`
    },
  },
}
</script>

<style scoped>
.versions-overlay {
  position: fixed;
  inset: 0;
  background: rgba(0, 0, 0, 0.3);
  z-index: 8000;
  display: flex;
  justify-content: flex-end;
}

.versions-panel {
  width: min(400px, 95vw);
  height: 100%;
  background: var(--surfacePrimary);
  border-left: 1px solid var(--divider);
  display: flex;
  flex-direction: column;
  box-shadow: -8px 0 32px rgba(0, 0, 0, 0.25);
  animation: vd-slide-in 0.22s ease;
}

@keyframes vd-slide-in {
  from { transform: translateX(100%); }
  to { transform: translateX(0); }
}

.versions-header {
  display: flex;
  align-items: center;
  gap: 0.5em;
  padding: 1em 1.2em;
  border-bottom: 1px solid var(--divider);
  flex-shrink: 0;
}

.versions-title {
  display: flex;
  align-items: center;
  gap: 0.3em;
  font-weight: 700;
  font-size: 1rem;
  color: var(--textPrimary);
  flex-shrink: 0;
}

.versions-title i { font-size: 1.1rem; color: var(--primaryColor, #2196f3); }

.versions-file-name {
  flex: 1;
  font-size: 0.8rem;
  color: var(--textSecondary);
  overflow: hidden;
  text-overflow: ellipsis;
  white-space: nowrap;
}

.versions-close {
  background: none;
  border: none;
  cursor: pointer;
  color: var(--textSecondary);
  display: flex;
  align-items: center;
  border-radius: 4px;
  padding: 0.2em;
  transition: background 0.15s;
}
.versions-close:hover { background: var(--divider); }

.versions-loading {
  display: flex;
  flex-direction: column;
  align-items: center;
  gap: 1em;
  padding: 3em;
  color: var(--textSecondary);
}

.vd-spinner {
  width: 28px;
  height: 28px;
  border: 3px solid var(--divider);
  border-top-color: var(--primaryColor, #2196f3);
  border-radius: 50%;
  animation: vd-spin 0.8s linear infinite;
}

@keyframes vd-spin { to { transform: rotate(360deg); } }

.versions-empty {
  display: flex;
  flex-direction: column;
  align-items: center;
  gap: 0.5em;
  color: var(--textSecondary);
  padding: 3em 2em;
  text-align: center;
}

.versions-empty i { font-size: 3rem; opacity: 0.3; }
.versions-empty p { margin: 0; font-size: 0.9rem; }
.versions-hint-text { font-size: 0.8rem; opacity: 0.7; }

.versions-list {
  flex: 1;
  overflow-y: auto;
  padding: 0.5em 0;
}

.version-item {
  display: flex;
  align-items: center;
  gap: 0.8em;
  padding: 0.7em 1.2em;
  border-bottom: 1px solid var(--divider);
  transition: background 0.15s;
}

.version-item:hover { background: rgba(0, 0, 0, 0.04); }
.version-item--restoring { opacity: 0.6; pointer-events: none; }

.version-icon i {
  font-size: 1.5rem;
  color: var(--textSecondary);
}

.version-info {
  flex: 1;
  display: flex;
  flex-direction: column;
  gap: 0.15em;
}

.version-time {
  font-size: 0.85rem;
  font-weight: 600;
  color: var(--textPrimary);
}

.version-size {
  font-size: 0.75rem;
  color: var(--textSecondary);
}

.version-actions {
  display: flex;
  align-items: center;
  gap: 0.3em;
}

.version-btn {
  background: none;
  border: 1px solid transparent;
  border-radius: 6px;
  cursor: pointer;
  display: flex;
  align-items: center;
  gap: 0.25em;
  padding: 0.3em 0.5em;
  font-size: 0.78rem;
  transition: background 0.15s, border-color 0.15s;
}

.version-btn:disabled { opacity: 0.4; cursor: not-allowed; }

.version-btn--restore {
  color: var(--primaryColor, #2196f3);
  border-color: var(--primaryColor, #2196f3);
}
.version-btn--restore:hover:not(:disabled) {
  background: rgba(33, 150, 243, 0.1);
}
.version-btn--restore i { font-size: 0.95rem; }

.version-btn--delete {
  color: var(--textSecondary);
  padding: 0.3em;
}
.version-btn--delete:hover:not(:disabled) {
  background: rgba(244, 67, 54, 0.12);
  color: #f44336;
  border-color: rgba(244, 67, 54, 0.3);
}
.version-btn--delete i { font-size: 1rem; }

.versions-footer {
  padding: 0.6em 1.2em;
  font-size: 0.72rem;
  color: var(--textSecondary);
  border-top: 1px solid var(--divider);
  text-align: center;
  flex-shrink: 0;
}
</style>
