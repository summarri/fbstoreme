<template>
  <div>
    <div class="card-title">
      <h2>WebDAV &amp; Rclone Config</h2>
    </div>

    <div class="card-content full webdav-config">
      <p class="desc">
        StoreMe exposes a WebDAV endpoint that lets you mount your files as a network drive
        or use tools like <strong>Rclone</strong> to sync and manage files from any device.
      </p>

      <!-- Source selector -->
      <div class="config-section" v-if="availableSources.length > 0">
        <label class="config-label">Source</label>
        <select class="input" v-model="selectedSource" @change="generateConfig">
          <option v-for="src in availableSources" :key="src" :value="src">{{ src }}</option>
        </select>
      </div>

      <!-- WebDAV URL -->
      <div class="config-section">
        <label class="config-label">WebDAV URL</label>
        <div class="copy-row">
          <input class="input copy-input" readonly :value="webdavUrl" />
          <button class="button button--flat copy-btn" @click="copy(webdavUrl)">
            <i class="material-icons">content_copy</i>
          </button>
        </div>
        <p class="config-hint">
          Use this URL in any WebDAV-compatible client (Windows mapped drive, macOS Finder, Cyberduck, etc.).
          Your username is your StoreMe username and the password is an API token (see below).
        </p>
      </div>

      <!-- API Token guidance -->
      <div class="config-section">
        <label class="config-label">Authentication</label>
        <p class="config-hint">
          WebDAV uses <strong>Basic Auth</strong>: username = your StoreMe username,
          password = an API token created in
          <a class="link" href="#" @click.prevent="goToApiKeys">Settings › API Tokens</a>.
        </p>
        <p class="config-hint">
          <strong>Tip:</strong> Create a dedicated API token with only the permissions you need
          for the WebDAV client.
        </p>
      </div>

      <!-- Rclone config -->
      <div class="config-section">
        <label class="config-label">Rclone Configuration Snippet</label>
        <p class="config-hint">
          Add this to your <code>~/.config/rclone/rclone.conf</code>
          (replace <code>YOUR_API_TOKEN</code> with an API token from Settings › API Tokens):
        </p>
        <div class="copy-row code-row">
          <pre class="config-block">{{ rcloneConfig }}</pre>
          <button class="button button--flat copy-btn copy-btn--top" @click="copy(rcloneConfig)">
            <i class="material-icons">content_copy</i>
          </button>
        </div>
      </div>

      <!-- Mount command -->
      <div class="config-section">
        <label class="config-label">Mount with Rclone</label>
        <p class="config-hint">After configuring rclone, mount your files with:</p>
        <div class="copy-row code-row">
          <pre class="config-block">{{ mountCommand }}</pre>
          <button class="button button--flat copy-btn copy-btn--top" @click="copy(mountCommand)">
            <i class="material-icons">content_copy</i>
          </button>
        </div>
      </div>

      <!-- Windows network drive -->
      <div class="config-section">
        <label class="config-label">Windows – Map as Network Drive</label>
        <ol class="config-steps">
          <li>Open <strong>File Explorer</strong> and right-click <em>This PC</em></li>
          <li>Choose <strong>Map network drive</strong></li>
          <li>Enter the WebDAV URL: <code>{{ webdavUrl }}</code></li>
          <li>Check <em>Connect using different credentials</em></li>
          <li>Username: your StoreMe username. Password: your API token</li>
        </ol>
      </div>

      <!-- macOS / Linux -->
      <div class="config-section">
        <label class="config-label">macOS – Connect in Finder</label>
        <ol class="config-steps">
          <li>In Finder press <kbd>⌘ K</kbd></li>
          <li>Enter: <code>{{ webdavUrl }}</code></li>
          <li>Authenticate with your username and API token</li>
        </ol>
      </div>

      <!-- Copy feedback -->
      <div v-if="copiedMsg" class="copy-toast">{{ copiedMsg }}</div>
    </div>
  </div>
</template>

<script>
import { state, mutations } from '@/store'

export default {
  name: 'WebdavConfig',

  data() {
    return {
      selectedSource: '',
      copiedMsg: '',
      copiedTimer: null,
    }
  },

  computed: {
    availableSources() {
      return Object.keys(state.sources.info || {})
    },
    webdavUrl() {
      const base = window.location.origin + (window.globalVars?.baseURL || '/')
      const src = this.selectedSource || 'default'
      return `${base}dav/${encodeURIComponent(src)}/`
    },
    remoteName() {
      return `storyme-${this.selectedSource || 'default'}`.replace(/[^a-zA-Z0-9-_]/g, '-')
    },
    rcloneConfig() {
      return `[${this.remoteName}]
type = webdav
url = ${this.webdavUrl}
vendor = other
user = YOUR_USERNAME
pass = YOUR_API_TOKEN`
    },
    mountCommand() {
      return `rclone mount ${this.remoteName}: ~/StoreMe --vfs-cache-mode writes`
    },
  },

  mounted() {
    const sources = this.availableSources
    if (sources.length > 0) {
      this.selectedSource = sources[0]
    }
  },

  methods: {
    generateConfig() {
      // reactive via computed
    },

    copy(text) {
      if (navigator.clipboard) {
        navigator.clipboard.writeText(text)
      } else {
        const el = document.createElement('textarea')
        el.value = text
        document.body.appendChild(el)
        el.select()
        document.execCommand('copy')
        document.body.removeChild(el)
      }
      clearTimeout(this.copiedTimer)
      this.copiedMsg = 'Copied!'
      this.copiedTimer = setTimeout(() => { this.copiedMsg = '' }, 2000)
    },

    goToApiKeys() {
      mutations.setActiveSettingsView('api-main')
    },
  },
}
</script>

<style scoped>
.webdav-config {
  max-width: 680px;
}

.desc {
  color: var(--textSecondary);
  margin-bottom: 1.5em;
  line-height: 1.6;
}

.config-section {
  margin-bottom: 1.8em;
}

.config-label {
  display: block;
  font-weight: 600;
  font-size: 0.9rem;
  margin-bottom: 0.4em;
  color: var(--textPrimary);
  text-transform: uppercase;
  letter-spacing: 0.04em;
  font-size: 0.78rem;
}

.config-hint {
  font-size: 0.85rem;
  color: var(--textSecondary);
  margin: 0.4em 0;
  line-height: 1.5;
}

.config-hint a.link {
  color: var(--primaryColor, #2196f3);
  text-decoration: none;
}
.config-hint a.link:hover { text-decoration: underline; }

.copy-row {
  display: flex;
  align-items: center;
  gap: 0.5em;
  margin-top: 0.4em;
}

.copy-input {
  flex: 1;
  font-family: monospace;
  font-size: 0.85rem;
}

.code-row {
  align-items: flex-start;
}

.config-block {
  flex: 1;
  background: var(--surfaceSecondary, rgba(0,0,0,0.08));
  border: 1px solid var(--divider);
  border-radius: 6px;
  padding: 0.8em 1em;
  font-size: 0.82rem;
  font-family: monospace;
  white-space: pre;
  overflow-x: auto;
  margin: 0;
  color: var(--textPrimary);
}

.copy-btn {
  flex-shrink: 0;
  padding: 0.4em 0.6em !important;
}

.copy-btn--top {
  margin-top: 0;
  align-self: flex-start;
}

.config-steps {
  font-size: 0.85rem;
  color: var(--textSecondary);
  padding-left: 1.4em;
  line-height: 1.8;
  margin-top: 0.4em;
}

.config-steps code, .config-hint code {
  background: var(--surfaceSecondary, rgba(0,0,0,0.08));
  padding: 0.1em 0.35em;
  border-radius: 3px;
  font-size: 0.9em;
  font-family: monospace;
}

kbd {
  background: var(--surfaceSecondary);
  border: 1px solid var(--divider);
  border-radius: 4px;
  padding: 0.1em 0.4em;
  font-size: 0.85em;
}

.copy-toast {
  position: fixed;
  bottom: 2em;
  left: 50%;
  transform: translateX(-50%);
  background: var(--primaryColor, #2196f3);
  color: #fff;
  padding: 0.5em 1.4em;
  border-radius: 20px;
  font-size: 0.85rem;
  font-weight: 500;
  z-index: 9999;
  pointer-events: none;
  box-shadow: 0 4px 12px rgba(0,0,0,0.3);
}
</style>
