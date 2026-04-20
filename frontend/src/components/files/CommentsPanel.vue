<template>
  <teleport to="body">
    <div v-if="visible" class="comments-overlay" @click.self="close">
      <div class="comments-panel" :class="{ dark: isDarkMode }">
        <!-- Header -->
        <div class="comments-header">
          <span class="comments-title">
            <i class="material-icons">comment</i>
            Comments
          </span>
          <span class="comments-file-name" :title="filePath">{{ fileName }}</span>
          <button class="comments-close" @click="close">
            <i class="material-icons">close</i>
          </button>
        </div>

        <!-- Loading -->
        <div v-if="loading" class="comments-loading">
          <div class="cm-spinner"></div>
          <span>Loading…</span>
        </div>

        <!-- Comment list -->
        <div v-else class="comments-list" ref="listEl">
          <div v-if="comments.length === 0" class="comments-empty">
            <i class="material-icons">chat_bubble_outline</i>
            <p>No comments yet. Be the first!</p>
          </div>
          <div
            v-for="c in comments"
            :key="c.id"
            class="comment-item"
          >
            <div class="comment-avatar">{{ c.username.charAt(0).toUpperCase() }}</div>
            <div class="comment-body">
              <div class="comment-meta">
                <span class="comment-user">{{ c.username }}</span>
                <span class="comment-time">{{ relTime(c.createdAt) }}</span>
                <button
                  v-if="canDelete(c)"
                  class="comment-delete"
                  @click="removeComment(c.id)"
                  title="Delete comment"
                >
                  <i class="material-icons">delete_outline</i>
                </button>
              </div>
              <p class="comment-text">{{ c.text }}</p>
            </div>
          </div>
        </div>

        <!-- Input area -->
        <div class="comments-input-area">
          <textarea
            class="comments-textarea"
            v-model="newText"
            placeholder="Write a comment…"
            rows="2"
            @keydown.ctrl.enter.prevent="submitComment"
            @keydown.meta.enter.prevent="submitComment"
          ></textarea>
          <button
            class="comments-submit"
            :disabled="!newText.trim() || submitting"
            @click="submitComment"
          >
            <i class="material-icons">send</i>
          </button>
        </div>
        <p class="comments-hint">Ctrl+Enter to send</p>
      </div>
    </div>
  </teleport>
</template>

<script>
import { state, getters } from '@/store'
import { listComments, addComment, deleteComment } from '@/api/comments'
import { notify } from '@/notify'

export default {
  name: 'CommentsPanel',

  props: {
    visible: {
      type: Boolean,
      default: false,
    },
    source: {
      type: String,
      default: '',
    },
    filePath: {
      type: String,
      default: '',
    },
  },

  emits: ['close'],

  data() {
    return {
      comments: [],
      loading: false,
      newText: '',
      submitting: false,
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
    currentUserId() {
      return state.user?.id || 0
    },
    isAdmin() {
      return state.user?.permissions?.admin || false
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
      try {
        this.comments = await listComments(this.source, this.filePath)
      } catch (err) {
        // error already shown by api
      } finally {
        this.loading = false
        this.$nextTick(() => this.scrollToBottom())
      }
    },

    async submitComment() {
      const text = this.newText.trim()
      if (!text || this.submitting) return
      this.submitting = true
      try {
        const comment = await addComment(this.source, this.filePath, text)
        this.comments.push(comment)
        this.newText = ''
        this.$nextTick(() => this.scrollToBottom())
      } catch (err) {
        notify.showError(err.message || 'Failed to add comment')
      } finally {
        this.submitting = false
      }
    },

    async removeComment(id) {
      try {
        await deleteComment(this.source, this.filePath, id)
        this.comments = this.comments.filter(c => c.id !== id)
      } catch (err) {
        notify.showError(err.message || 'Failed to delete comment')
      }
    },

    canDelete(comment) {
      return this.isAdmin || comment.userId === this.currentUserId
    },

    close() {
      this.$emit('close')
    },

    scrollToBottom() {
      const el = this.$refs.listEl
      if (el) el.scrollTop = el.scrollHeight
    },

    relTime(iso) {
      if (!iso) return ''
      const diff = Math.floor((Date.now() - new Date(iso).getTime()) / 1000)
      if (diff < 60) return 'Just now'
      if (diff < 3600) return `${Math.floor(diff / 60)}m ago`
      if (diff < 86400) return `${Math.floor(diff / 3600)}h ago`
      if (diff < 604800) return `${Math.floor(diff / 86400)}d ago`
      return new Date(iso).toLocaleDateString()
    },
  },
}
</script>

<style scoped>
.comments-overlay {
  position: fixed;
  inset: 0;
  background: rgba(0,0,0,0.3);
  z-index: 8000;
  display: flex;
  justify-content: flex-end;
}

.comments-panel {
  width: min(420px, 95vw);
  height: 100%;
  background: var(--surfacePrimary);
  border-left: 1px solid var(--divider);
  display: flex;
  flex-direction: column;
  box-shadow: -8px 0 32px rgba(0,0,0,0.25);
  animation: slide-in 0.22s ease;
}

@keyframes slide-in {
  from { transform: translateX(100%); }
  to { transform: translateX(0); }
}

.comments-header {
  display: flex;
  align-items: center;
  gap: 0.5em;
  padding: 1em 1.2em;
  border-bottom: 1px solid var(--divider);
  flex-shrink: 0;
}

.comments-title {
  display: flex;
  align-items: center;
  gap: 0.3em;
  font-weight: 700;
  font-size: 1rem;
  color: var(--textPrimary);
  flex-shrink: 0;
}

.comments-title i { font-size: 1.1rem; color: var(--primaryColor, #2196f3); }

.comments-file-name {
  flex: 1;
  font-size: 0.8rem;
  color: var(--textSecondary);
  overflow: hidden;
  text-overflow: ellipsis;
  white-space: nowrap;
}

.comments-close {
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
.comments-close:hover { background: var(--divider); }

.comments-loading {
  display: flex;
  flex-direction: column;
  align-items: center;
  gap: 1em;
  padding: 3em;
  color: var(--textSecondary);
}

.cm-spinner {
  width: 28px;
  height: 28px;
  border: 3px solid var(--divider);
  border-top-color: var(--primaryColor, #2196f3);
  border-radius: 50%;
  animation: spin 0.8s linear infinite;
}

@keyframes spin { to { transform: rotate(360deg); } }

.comments-list {
  flex: 1;
  overflow-y: auto;
  padding: 0.8em 1.2em;
  display: flex;
  flex-direction: column;
  gap: 0.8em;
}

.comments-empty {
  display: flex;
  flex-direction: column;
  align-items: center;
  gap: 0.5em;
  color: var(--textSecondary);
  padding: 3em 1em;
  text-align: center;
}

.comments-empty i { font-size: 2.5rem; opacity: 0.35; }
.comments-empty p { margin: 0; font-size: 0.9rem; }

.comment-item {
  display: flex;
  gap: 0.7em;
  align-items: flex-start;
}

.comment-avatar {
  width: 32px;
  height: 32px;
  border-radius: 50%;
  background: var(--primaryColor, #2196f3);
  color: #fff;
  display: flex;
  align-items: center;
  justify-content: center;
  font-size: 0.8rem;
  font-weight: 700;
  flex-shrink: 0;
}

.comment-body {
  flex: 1;
  min-width: 0;
}

.comment-meta {
  display: flex;
  align-items: center;
  gap: 0.5em;
  margin-bottom: 0.25em;
}

.comment-user {
  font-weight: 600;
  font-size: 0.82rem;
  color: var(--textPrimary);
}

.comment-time {
  font-size: 0.72rem;
  color: var(--textSecondary);
}

.comment-delete {
  background: none;
  border: none;
  cursor: pointer;
  color: var(--textSecondary);
  display: flex;
  align-items: center;
  padding: 0.1em;
  border-radius: 3px;
  margin-left: auto;
  opacity: 0;
  transition: opacity 0.15s, background 0.15s;
}

.comment-item:hover .comment-delete { opacity: 1; }
.comment-delete:hover { background: rgba(244,67,54,0.12); color: #f44336; }
.comment-delete i { font-size: 0.9rem; }

.comment-text {
  font-size: 0.85rem;
  color: var(--textPrimary);
  margin: 0;
  line-height: 1.5;
  word-break: break-word;
  white-space: pre-wrap;
}

.comments-input-area {
  display: flex;
  gap: 0.5em;
  padding: 0.8em 1.2em 0.4em;
  border-top: 1px solid var(--divider);
  flex-shrink: 0;
}

.comments-textarea {
  flex: 1;
  background: var(--surfaceSecondary, rgba(0,0,0,0.06));
  border: 1px solid var(--divider);
  border-radius: 8px;
  padding: 0.5em 0.8em;
  color: var(--textPrimary);
  font-size: 0.85rem;
  resize: none;
  font-family: inherit;
  line-height: 1.5;
  outline: none;
  transition: border-color 0.15s;
}

.comments-textarea:focus {
  border-color: var(--primaryColor, #2196f3);
}

.comments-submit {
  background: var(--primaryColor, #2196f3);
  border: none;
  border-radius: 8px;
  color: #fff;
  padding: 0.5em 0.7em;
  cursor: pointer;
  display: flex;
  align-items: center;
  align-self: flex-end;
  transition: opacity 0.15s;
  flex-shrink: 0;
}

.comments-submit:disabled { opacity: 0.4; cursor: not-allowed; }
.comments-submit i { font-size: 1rem; }

.comments-hint {
  font-size: 0.72rem;
  color: var(--textSecondary);
  margin: 0 1.2em 0.6em;
  text-align: right;
  padding: 0;
}
</style>
