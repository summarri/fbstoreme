<template>
  <div class="trash-wrap" :class="{ dark: isDarkMode }">

    <!-- Top bar -->
    <div class="trash-topbar">
      <h1 class="trash-title">
        <i class="material-symbols-outlined">delete</i>
        Trash
      </h1>
      <div class="trash-actions" v-if="items.length > 0">
        <button class="trash-btn trash-btn--danger" @click="confirmEmptyTrash">
          <i class="material-symbols-outlined">delete_forever</i>
          Empty Trash
        </button>
      </div>
    </div>

    <!-- Source selector -->
    <div class="trash-source-bar" v-if="availableSources.length > 1">
      <label class="trash-source-label">Source:</label>
      <select class="trash-source-select" v-model="selectedSource" @change="loadTrash">
        <option v-for="src in availableSources" :key="src" :value="src">{{ src }}</option>
      </select>
    </div>

    <!-- Loading -->
    <div v-if="loading" class="trash-state">
      <div class="trash-spinner"></div>
      <span>Loading…</span>
    </div>

    <!-- Error -->
    <div v-else-if="error" class="trash-state trash-state--error">
      <i class="material-symbols-outlined">error</i>
      <span>{{ error }}</span>
    </div>

    <!-- Empty -->
    <div v-else-if="items.length === 0" class="trash-empty">
      <i class="material-symbols-outlined trash-empty-icon">delete_sweep</i>
      <p class="trash-empty-text">Trash is empty</p>
      <p class="trash-empty-sub">Deleted files will appear here and can be restored.</p>
    </div>

    <!-- Trash items list -->
    <div v-else class="trash-list">
      <div class="trash-list-header">
        <span class="tcol tcol-icon"></span>
        <span class="tcol tcol-name">Name</span>
        <span class="tcol tcol-original">Original Path</span>
        <span class="tcol tcol-size">Size</span>
        <span class="tcol tcol-deleted">Deleted</span>
        <span class="tcol tcol-actions"></span>
      </div>

      <div
        v-for="item in items"
        :key="item.name"
        class="trash-row"
      >
        <span class="tcol tcol-icon">
          <i class="material-symbols-outlined">{{ item.isDir ? 'folder' : fileIcon(item.name) }}</i>
        </span>
        <span class="tcol tcol-name" :title="item.name">{{ item.name }}</span>
        <span class="tcol tcol-original" :title="item.originalPath">{{ item.originalPath }}</span>
        <span class="tcol tcol-size">{{ humanSize(item.size) }}</span>
        <span class="tcol tcol-deleted">{{ relativeTime(item.deletedAt) }}</span>
        <span class="tcol tcol-actions">
          <button
            class="trash-item-btn trash-item-btn--restore"
            @click="restoreItem(item)"
            title="Restore"
          >
            <i class="material-symbols-outlined">restore_from_trash</i>
          </button>
          <button
            class="trash-item-btn trash-item-btn--delete"
            @click="permanentDelete(item)"
            title="Delete permanently"
          >
            <i class="material-symbols-outlined">delete_forever</i>
          </button>
        </span>
      </div>
    </div>

    <!-- Confirm dialog -->
    <div v-if="confirmDialog" class="trash-confirm-overlay" @click.self="confirmDialog = null">
      <div class="trash-confirm-modal">
        <h3>{{ confirmDialog.title }}</h3>
        <p>{{ confirmDialog.message }}</p>
        <div class="trash-confirm-actions">
          <button class="trash-btn" @click="confirmDialog = null">Cancel</button>
          <button class="trash-btn trash-btn--danger" @click="confirmDialog.action">{{ confirmDialog.okLabel }}</button>
        </div>
      </div>
    </div>

  </div>
</template>

<script>
import { state } from '@/store'
import { listTrash, restoreTrashItem, deleteTrashItem, emptyTrash } from '@/api/trash'
import { notify } from '@/notify'

export default {
  name: 'Trash',

  data() {
    return {
      loading: false,
      error: null,
      items: [],
      selectedSource: '',
      confirmDialog: null,
    }
  },

  computed: {
    isDarkMode() {
      return state.user.darkMode
    },
    availableSources() {
      const info = state.sources.info
      if (!info) return []
      return Object.keys(info)
    },
  },

  async mounted() {
    // Pick first available source
    const sources = this.availableSources
    if (sources.length > 0) {
      this.selectedSource = sources[0]
    } else {
      this.selectedSource = state.sources.current || ''
    }
    await this.loadTrash()
  },

  methods: {
    async loadTrash() {
      if (!this.selectedSource) return
      this.loading = true
      this.error = null
      try {
        this.items = await listTrash(this.selectedSource)
      } catch (err) {
        this.error = err.message || 'Failed to load trash'
      } finally {
        this.loading = false
      }
    },

    async restoreItem(item) {
      try {
        await restoreTrashItem(this.selectedSource, item.name)
        notify.showSuccess(`Restored: ${item.name}`)
        await this.loadTrash()
      } catch (err) {
        notify.showError(err.message || 'Failed to restore item')
      }
    },

    permanentDelete(item) {
      this.confirmDialog = {
        title: 'Delete permanently?',
        message: `"${item.name}" will be permanently deleted and cannot be recovered.`,
        okLabel: 'Delete',
        action: async () => {
          this.confirmDialog = null
          try {
            await deleteTrashItem(this.selectedSource, item.name)
            notify.showSuccess(`Deleted: ${item.name}`)
            await this.loadTrash()
          } catch (err) {
            notify.showError(err.message || 'Failed to delete item')
          }
        },
      }
    },

    confirmEmptyTrash() {
      this.confirmDialog = {
        title: 'Empty Trash?',
        message: 'All items in the trash will be permanently deleted. This cannot be undone.',
        okLabel: 'Empty Trash',
        action: async () => {
          this.confirmDialog = null
          try {
            await emptyTrash(this.selectedSource)
            notify.showSuccess('Trash emptied')
            await this.loadTrash()
          } catch (err) {
            notify.showError(err.message || 'Failed to empty trash')
          }
        },
      }
    },

    humanSize(bytes) {
      if (!bytes || bytes === 0) return '—'
      const units = ['B', 'KB', 'MB', 'GB', 'TB']
      let i = 0
      let val = bytes
      while (val >= 1024 && i < units.length - 1) {
        val /= 1024
        i++
      }
      return `${val.toFixed(1)} ${units[i]}`
    },

    relativeTime(iso) {
      if (!iso) return '—'
      const now = Date.now()
      const then = new Date(iso).getTime()
      const diff = Math.floor((now - then) / 1000)
      if (diff < 60) return 'Just now'
      if (diff < 3600) return `${Math.floor(diff / 60)}m ago`
      if (diff < 86400) return `${Math.floor(diff / 3600)}h ago`
      if (diff < 2592000) return `${Math.floor(diff / 86400)}d ago`
      return new Date(iso).toLocaleDateString()
    },

    fileIcon(name) {
      const ext = (name.split('.').pop() || '').toLowerCase()
      const map = {
        pdf: 'picture_as_pdf',
        jpg: 'image', jpeg: 'image', png: 'image', gif: 'image', webp: 'image', svg: 'image',
        mp4: 'movie', mkv: 'movie', avi: 'movie', mov: 'movie',
        mp3: 'audio_file', wav: 'audio_file', flac: 'audio_file', ogg: 'audio_file',
        zip: 'folder_zip', tar: 'folder_zip', gz: 'folder_zip', rar: 'folder_zip',
        doc: 'description', docx: 'description',
        xls: 'table_chart', xlsx: 'table_chart',
        ppt: 'slideshow', pptx: 'slideshow',
        txt: 'text_snippet', md: 'text_snippet',
        js: 'code', ts: 'code', go: 'code', py: 'code', html: 'code', css: 'code',
      }
      return map[ext] || 'insert_drive_file'
    },
  },
}
</script>

<style scoped>
.trash-wrap {
  padding: 2em;
  max-width: min(1600px, calc(100vw - 4em));
  width: 100%;
  box-sizing: border-box;
  margin: 0 auto;
  color: var(--textPrimary);
  min-height: 100vh;
}

/* Top bar */
.trash-topbar {
  display: flex;
  align-items: center;
  justify-content: space-between;
  margin-bottom: 1.5em;
}

.trash-title {
  display: flex;
  align-items: center;
  gap: 0.4em;
  font-size: 1.6rem;
  font-weight: 700;
  margin: 0;
  color: var(--textPrimary);
}

.trash-title i {
  font-size: 1.8rem;
  color: var(--error, #f44336);
}

/* Source selector */
.trash-source-bar {
  display: flex;
  align-items: center;
  gap: 0.6em;
  margin-bottom: 1.5em;
}

.trash-source-label {
  font-size: 0.9rem;
  color: var(--textSecondary);
  font-weight: 500;
}

.trash-source-select {
  background: var(--surfacePrimary);
  border: 1px solid var(--divider);
  border-radius: 6px;
  padding: 0.35em 0.8em;
  color: var(--textPrimary);
  font-size: 0.9rem;
  cursor: pointer;
}

/* States */
.trash-state {
  display: flex;
  flex-direction: column;
  align-items: center;
  gap: 1em;
  padding: 4em;
  color: var(--textSecondary);
}

.trash-state--error {
  color: var(--error, #f44336);
}

.trash-spinner {
  width: 36px;
  height: 36px;
  border: 3px solid var(--divider);
  border-top-color: var(--primaryColor, #2196f3);
  border-radius: 50%;
  animation: spin 0.8s linear infinite;
}

@keyframes spin { to { transform: rotate(360deg); } }

/* Empty */
.trash-empty {
  display: flex;
  flex-direction: column;
  align-items: center;
  gap: 0.6em;
  padding: 5em 2em;
  color: var(--textSecondary);
}

.trash-empty-icon {
  font-size: 4rem;
  opacity: 0.4;
}

.trash-empty-text {
  font-size: 1.2rem;
  font-weight: 600;
  margin: 0;
}

.trash-empty-sub {
  font-size: 0.9rem;
  margin: 0;
  opacity: 0.8;
}

/* List */
.trash-list {
  background: var(--surfacePrimary);
  border: 1px solid var(--divider);
  border-radius: 10px;
  overflow: hidden;
}

.trash-list-header {
  display: flex;
  align-items: center;
  padding: 0.7em 1em;
  background: var(--surfaceSecondary, rgba(0,0,0,0.05));
  border-bottom: 1px solid var(--divider);
  font-size: 0.78rem;
  font-weight: 600;
  text-transform: uppercase;
  letter-spacing: 0.05em;
  color: var(--textSecondary);
}

.trash-row {
  display: flex;
  align-items: center;
  padding: 0.7em 1em;
  border-bottom: 1px solid var(--divider);
  transition: background 0.15s;
}

.trash-row:last-child {
  border-bottom: none;
}

.trash-row:hover {
  background: var(--surfaceSecondary, rgba(0,0,0,0.04));
}

.tcol {
  overflow: hidden;
  text-overflow: ellipsis;
  white-space: nowrap;
}

.tcol-icon {
  width: 2.2em;
  flex-shrink: 0;
  display: flex;
  align-items: center;
}

.tcol-icon i {
  font-size: 1.3rem;
  color: var(--textSecondary);
}

.tcol-name {
  flex: 2;
  font-weight: 500;
  padding-right: 1em;
}

.tcol-original {
  flex: 3;
  color: var(--textSecondary);
  font-size: 0.85rem;
  padding-right: 1em;
}

.tcol-size {
  width: 6em;
  flex-shrink: 0;
  color: var(--textSecondary);
  font-size: 0.85rem;
}

.tcol-deleted {
  width: 7em;
  flex-shrink: 0;
  color: var(--textSecondary);
  font-size: 0.85rem;
}

.tcol-actions {
  flex-shrink: 0;
  display: flex;
  gap: 0.3em;
}

/* Buttons */
.trash-btn {
  display: flex;
  align-items: center;
  gap: 0.4em;
  padding: 0.5em 1em;
  border: none;
  border-radius: 6px;
  font-size: 0.85rem;
  font-weight: 500;
  cursor: pointer;
  background: var(--surfaceSecondary, rgba(0,0,0,0.08));
  color: var(--textPrimary);
  transition: background 0.15s;
}

.trash-btn:hover {
  background: var(--divider);
}

.trash-btn--danger {
  background: rgba(244, 67, 54, 0.12);
  color: #f44336;
}

.trash-btn--danger:hover {
  background: rgba(244, 67, 54, 0.22);
}

.trash-item-btn {
  background: none;
  border: none;
  cursor: pointer;
  border-radius: 6px;
  padding: 0.3em;
  display: flex;
  align-items: center;
  transition: background 0.15s;
}

.trash-item-btn i {
  font-size: 1.1rem;
}

.trash-item-btn--restore {
  color: var(--primaryColor, #2196f3);
}

.trash-item-btn--restore:hover {
  background: rgba(33, 150, 243, 0.12);
}

.trash-item-btn--delete {
  color: #f44336;
}

.trash-item-btn--delete:hover {
  background: rgba(244, 67, 54, 0.12);
}

/* Confirm dialog */
.trash-confirm-overlay {
  position: fixed;
  inset: 0;
  background: rgba(0,0,0,0.5);
  display: flex;
  align-items: center;
  justify-content: center;
  z-index: 9999;
}

.trash-confirm-modal {
  background: var(--surfacePrimary);
  border: 1px solid var(--divider);
  border-radius: 12px;
  padding: 2em;
  max-width: 420px;
  width: 90%;
  box-shadow: 0 20px 60px rgba(0,0,0,0.4);
}

.trash-confirm-modal h3 {
  margin: 0 0 0.6em;
  font-size: 1.1rem;
  color: var(--textPrimary);
}

.trash-confirm-modal p {
  margin: 0 0 1.5em;
  color: var(--textSecondary);
  font-size: 0.9rem;
}

.trash-confirm-actions {
  display: flex;
  gap: 0.8em;
  justify-content: flex-end;
}
</style>
