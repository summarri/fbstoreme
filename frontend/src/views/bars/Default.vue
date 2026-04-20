<template>
  <header v-if="!isOnlyOffice" :class="['flexbar', { 'dark-mode-header': isDarkMode }]" :style="headerOffset">
    <action
      v-if="!disableNavButtons"
      icon="close_back"
      :label="$t('general.close')"
      :disabled="isDisabledMultiAction"
      @action="multiAction"
    />
    <div class="search-bar-container" :class="{ disabled: isDisabled }" 
         v-if="showSearch && !isSearchActive" @click="openSearch" >
      <i class="material-icons">search</i>
      <input 
        type="text" 
        id="search-bar-input" 
        :placeholder="$t('general.search', { suffix: '...' })" 
        readonly
      />
    </div>
    <title v-if="!showSearch" class="topTitle">{{ getTopTitle }}</title>
    <action
      v-if="isListingView && !disableNavButtons"
      class="menu-button"
      :icon="viewIcon"
      :label="$t('buttons.switchView')"
      @action="switchView"
      :disabled="isDisabled"
    />
    <action
      class="overflow-menu-button"
      v-else-if="!isListingView && !showQuickSave"
      :icon="iconName"
      :disabled="noItems"
      @click="toggleOverflow"
    />
    <action
      class="save-button"
      v-else-if="showQuickSave"
      id="save-button"
      icon="save"
      :label="$t('general.save')"
      @action="save()"
    />

    <!-- Right side: toggles + user chip + logout -->
    <div class="hdr-right" v-if="isLoggedInUser">
      <!-- Quick upload (only when in a file listing with a source) -->
      <button v-if="canUpload" class="hdr-btn hdr-upload-btn" @click="quickUpload"
        title="Upload files">
        <i class="material-icons">upload</i>
      </button>
      <!-- Notification bell -->
      <div class="hdr-notif-wrap" ref="notifWrap">
        <button class="hdr-btn hdr-notif-btn" @click="toggleNotifPanel" title="Notifications">
          <i class="material-icons">notifications</i>
          <span v-if="unreadCount > 0" class="hdr-notif-badge">{{ unreadCount > 9 ? '9+' : unreadCount }}</span>
        </button>
        <div v-if="showNotifPanel" class="hdr-notif-panel">
          <div class="hdr-notif-header">
            <span>Notifications</span>
            <button class="hdr-notif-clear" @click="clearNotifications" v-if="notifHistory.length > 0">Clear all</button>
          </div>
          <div v-if="notifHistory.length === 0" class="hdr-notif-empty">
            <i class="material-icons">notifications_none</i>
            <span>No notifications</span>
          </div>
          <div v-else class="hdr-notif-list">
            <div
              v-for="n in [...notifHistory].reverse().slice(0, 20)"
              :key="n.id"
              class="hdr-notif-item"
              :class="'hdr-notif-item--' + n.type"
            >
              <i class="material-icons hdr-notif-icon">{{ notifIcon(n.type) }}</i>
              <div class="hdr-notif-body">
                <span class="hdr-notif-msg">{{ n.message }}</span>
                <span class="hdr-notif-time">{{ relativeTime(n.timestamp) }}</span>
              </div>
            </div>
          </div>
        </div>
      </div>
      <!-- Keyboard shortcuts help -->
      <button class="hdr-btn" @click="showShortcuts = true" title="Keyboard shortcuts (?)">
        <i class="material-icons">keyboard</i>
      </button>
      <button class="hdr-btn" :class="{ active: singleClick }" @click="toggleSingleClick"
        :title="$t('index.toggleClick')">
        <i class="material-icons">ads_click</i>
      </button>
      <button class="hdr-btn" :class="{ active: isDarkMode }" @click="toggleDarkMode"
        :title="$t('index.toggleDark')">
        <i class="material-icons">dark_mode</i>
      </button>
      <div class="hdr-user-chip" @click="goToSettings">
        <div class="hdr-avatar">{{ userInitial }}</div>
        <span class="hdr-username">{{ username }}</span>
      </div>
      <button class="hdr-btn" v-if="canLogout" @click="logout" :title="$t('general.logout')">
        <i class="material-icons">exit_to_app</i>
      </button>
    </div>
  </header>

  <!-- Keyboard shortcuts overlay -->
  <teleport to="body">
    <div v-if="showShortcuts" class="ks-overlay" @click.self="showShortcuts = false">
      <div class="ks-modal">
        <div class="ks-header">
          <span class="ks-title">Keyboard Shortcuts</span>
          <button class="ks-close" @click="showShortcuts = false">
            <i class="material-icons">close</i>
          </button>
        </div>
        <div class="ks-body">
          <div class="ks-section">
            <div class="ks-section-title">Navigation</div>
            <div class="ks-row"><kbd>Ctrl</kbd><kbd>B</kbd><span>Toggle sidebar</span></div>
            <div class="ks-row"><kbd>/</kbd><span>Focus search</span></div>
            <div class="ks-row"><kbd>?</kbd><span>Show this panel</span></div>
            <div class="ks-row"><kbd>Esc</kbd><span>Close prompt / deselect</span></div>
          </div>
          <div class="ks-section">
            <div class="ks-section-title">File Actions</div>
            <div class="ks-row"><kbd>F2</kbd><span>Rename selected</span></div>
            <div class="ks-row"><kbd>Del</kbd><span>Delete selected</span></div>
            <div class="ks-row"><kbd>Ctrl</kbd><kbd>A</kbd><span>Select all</span></div>
            <div class="ks-row"><kbd>Ctrl</kbd><kbd>X</kbd><span>Cut</span></div>
            <div class="ks-row"><kbd>Ctrl</kbd><kbd>C</kbd><span>Copy</span></div>
            <div class="ks-row"><kbd>Ctrl</kbd><kbd>V</kbd><span>Paste</span></div>
            <div class="ks-row"><kbd>Ctrl</kbd><kbd>U</kbd><span>Upload files</span></div>
          </div>
          <div class="ks-section">
            <div class="ks-section-title">View</div>
            <div class="ks-row"><kbd>Ctrl</kbd><kbd>1</kbd><span>List view</span></div>
            <div class="ks-row"><kbd>Ctrl</kbd><kbd>2</kbd><span>Grid view</span></div>
          </div>
        </div>
      </div>
    </div>
  </teleport>

  <!-- Comments Panel -->
  <CommentsPanel
    :visible="commentsVisible"
    :source="commentsSource"
    :file-path="commentsPath"
    @close="closeComments"
  />

  <!-- Versions Drawer -->
  <VersionsDrawer
    :visible="versionsVisible"
    :source="versionsSource"
    :file-path="versionsPath"
    @close="closeVersions"
  />
</template>

<script>
import router from "@/router";
import buttons from "@/utils/buttons";
import { notify } from "@/notify";
import { getters, state, mutations } from "@/store";
import Action from "@/components/Action.vue";
import { globalVars } from "@/utils/constants";
import { url } from "@/utils";
import * as auth from "@/utils/auth";
import CommentsPanel from "@/components/files/CommentsPanel.vue";
import VersionsDrawer from "@/components/files/VersionsDrawer.vue";

export default {
  name: "UnifiedHeader",
  components: {
    Action,
    CommentsPanel,
    VersionsDrawer,
  },
  data() {
    return {
      viewModes: ["list", "normal", "icons"],
      showShortcuts: false,
      showNotifPanel: false,
      lastSeenNotifCount: parseInt(localStorage.getItem('lastSeenNotifCount') || '0', 10),
    };
  },
  mounted() {
    this._ksHandler = (e) => {
      if (e.key === '?' && !e.ctrlKey && !e.metaKey && !['INPUT','TEXTAREA'].includes(e.target.tagName)) {
        this.showShortcuts = !this.showShortcuts;
      }
      if (e.key === 'Escape' && this.showShortcuts) {
        this.showShortcuts = false;
      }
      if (e.key === 'Escape' && this.showNotifPanel) {
        this.showNotifPanel = false;
      }
    };
    document.addEventListener('keydown', this._ksHandler);
    this._outsideClickHandler = (e) => {
      if (this.showNotifPanel && this.$refs.notifWrap && !this.$refs.notifWrap.contains(e.target)) {
        this.showNotifPanel = false;
      }
    };
    document.addEventListener('mousedown', this._outsideClickHandler);
  },
  beforeUnmount() {
    document.removeEventListener('keydown', this._ksHandler);
    document.removeEventListener('mousedown', this._outsideClickHandler);
  },
  computed: {
    getTopTitle() {
      if (getters.isSettings()) {
        return this.$t("general.settings");
      }
      if (getters.isShare()) {
        if (state.req?.type === "directory" || state.shareInfo?.shareType === "upload") {
          return state.shareInfo?.title;
        }
        return state.req.name;
      }
      const currentTool = getters.currentTool();
      if (currentTool) {
        return currentTool.name;
      }
      return state.req.name;
    },
    showQuickSave() {
      if (getters.currentView() != "editor" || !state.user.permissions.modify) {
        return false;
      }
      return state.user.editorQuickSave;
    },
    disableNavButtons() {
      const isShare = getters.isShare();
      const regularDisabled = globalVars.disableNavButtons && this.isListingView;
      const shareDisabled = isShare && state.shareInfo?.hideNavButtons && getters.currentView() == "listingView";
      const uploadShare = isShare && state.shareInfo?.shareType === "upload"
      return regularDisabled || shareDisabled || uploadShare;
    },
    isOnlyOffice() {
      return getters.currentView() === "onlyOfficeEditor";
    },
    isListingView() {
      return getters.currentView() == "listingView";
    },
    iconName() {
      return getters.currentPromptName() === "OverflowMenu"
        ? "keyboard_arrow_up"
        : "more_vert";
    },
    viewIcon() {
      const icons = {
        list: "view_list",
        compact: "view_list",
        normal: "view_module",
        gallery: "grid_view",
      };
      return icons[getters.viewMode()] || "grid_view";
    },
    isShare() {
      return getters.isShare();
    },
    noItems() {
      return !state.contextMenuHasItems && !getters.isPreviewView();
    },
    showEdit() {
      return window.location.hash != "#edit" && state.user.permissions.modify;
    },
    showDelete() {
      return state.user.permissions.modify && getters.currentView() == "preview";
    },
    showSave() {
      return getters.currentView() == "editor" && state.user.permissions.modify;
    },
    showSearch() {
      return getters.isLoggedIn() && getters.currentView() === "listingView" && !getters.isShare();
    },
    isSearchActive() {
      return state.isSearchActive;
    },
    isDisabled() {
      return state.isSearchActive || getters.currentPromptName() != "";
    },
    isDisabledMultiAction() {
      const regularDisabled = getters.isStickySidebar() && getters.multibuttonState() === "menu";
      const shareDisabled = state.shareInfo?.disableSidebar && getters.multibuttonState() === "menu";
      return this.isDisabled || regularDisabled || shareDisabled;
    },
    showSwitchView() {
      return getters.currentView() === "listingView";
    },
    showSidebarToggle() {
      return getters.currentView() === "listingView";
    },
    req() {
      return state.req;
    },
    isDarkMode() {
      return getters.isDarkMode();
    },
    isSettings() {
      return getters.isSettings();
    },
    isLoggedInUser() {
      return getters.isLoggedIn() && state.user?.username !== 'anonymous';
    },
    singleClick: () => state.user?.singleClick,
    username: () => state.user?.username || '',
    userInitial() {
      return (state.user?.username || '?').charAt(0).toUpperCase();
    },
    canLogout: () => !globalVars.noAuth && state.user?.username !== 'anonymous',
    canUpload() {
      return this.isListingView && !getters.isShare() &&
        (state.user?.permissions?.create || state.user?.permissions?.admin);
    },
    headerOffset() {
      if (getters.isStickySidebar() && getters.isSidebarVisible() && !getters.isMobile()) {
        const w = getters.sidebarWidth();
        return { left: `${w}em`, width: `calc(100% - ${w}em)` };
      }
      return {};
    },
    notifHistory() {
      return state.notificationHistory || [];
    },
    unreadCount() {
      const total = this.notifHistory.length;
      return Math.max(0, total - this.lastSeenNotifCount);
    },
    commentsVisible() { return state.commentsPanel.visible; },
    commentsSource() { return state.commentsPanel.source; },
    commentsPath() { return state.commentsPanel.path; },
    versionsVisible() { return state.versionsDrawer.visible; },
    versionsSource() { return state.versionsDrawer.source; },
    versionsPath() { return state.versionsDrawer.path; },
  },
  methods: {
    openSearch() {
      if (!state.isSearchActive && !this.isDisabled) {
        mutations.closeHovers();
        mutations.closeSidebar();
        mutations.resetSelected();
        mutations.setSearch(true);
        // this is hear to allow for animation
        setTimeout(() => {
          const resultList = document.getElementById("result-list");
          resultList.classList.add("active");
          document.getElementById("search-input").focus();
        }, 100);
      }
    },
    async save() {
      const button = "save";
      buttons.loading("save");
      try {
        // Call the editor's save handler directly
        if (state.editorSaveHandler) {
          await state.editorSaveHandler();
          buttons.success(button);
          // Note: Success notification is shown by the editor
        } else {
          const errorMsg = "No editor save handler registered";
          notify.showError(errorMsg);
          throw new Error(errorMsg);
        }
      } catch (e) {
        buttons.done(button);
        // Note: Error notification is already shown by the editor
        throw e; // Re-throw so caller knows save failed
      }
    },
    toggleOverflow() {
      if (getters.currentPromptName() === "OverflowMenu") {
        mutations.closeHovers();
      } else {
        mutations.showPrompt({ name: "OverflowMenu" });
      }
    },
    switchView() {
      mutations.closeHovers();
      const index = this.viewModes.indexOf(getters.viewMode());
      const next = (index + 1) % this.viewModes.length;
      const newViewMode = this.viewModes[next];
      mutations.updateDisplayPreferences({ viewMode: newViewMode });
      mutations.updateCurrentUser({ viewMode: newViewMode });
    },
    multiAction() {
      const cv = getters.currentView();

      // Check for unsaved editor changes before navigation
      if (cv === "editor" && state.editorDirty) {
        this.showSaveBeforeExitPrompt(() => this.performNavigation(cv));
        return;
      }

      this.performNavigation(cv);
    },
    performNavigation(cv) {
      if (cv == "listingView" || ( getters.isShare() && !getters.multibuttonState() === "close")) {
        mutations.toggleSidebar();
      } else if (cv == "settings" && state.isMobile) {
        mutations.toggleSidebar();
      } else {
        mutations.closeHovers();
        if (cv === "settings") {
          if (state.previousHistoryItem?.name) {
            url.goToItem(state.previousHistoryItem.source, state.previousHistoryItem.path, state.previousHistoryItem);
            return;
          }
          router.push({ path: "/files" });
          return;
        }
        if (getters.isPreviewView()) {
          if (state.previousHistoryItem?.name) {
            url.goToItem(state.previousHistoryItem.source, state.previousHistoryItem.path, state.previousHistoryItem);
            return;
          } else {
            // navigate to parent directory of current url
            const parentPath = url.removeLastDir(state.route.path);
            router.push({ path: parentPath });
          }
          return;
        }

        router.go(-1);
      }
    },
    quickUpload() {
      mutations.showPrompt({ name: "upload" });
    },
    toggleNotifPanel() {
      this.showNotifPanel = !this.showNotifPanel;
      if (this.showNotifPanel) {
        // Mark all as seen
        this.lastSeenNotifCount = this.notifHistory.length;
        localStorage.setItem('lastSeenNotifCount', String(this.lastSeenNotifCount));
      }
    },
    clearNotifications() {
      state.notificationHistory = [];
      this.lastSeenNotifCount = 0;
      localStorage.setItem('lastSeenNotifCount', '0');
      sessionStorage.removeItem('notificationHistory');
    },
    notifIcon(type) {
      const map = { success: 'check_circle', error: 'error', warning: 'warning', info: 'info' };
      return map[type] || 'notifications';
    },
    relativeTime(ts) {
      if (!ts) return '';
      const diff = Math.floor((Date.now() - ts) / 1000);
      if (diff < 60) return 'Just now';
      if (diff < 3600) return `${Math.floor(diff / 60)}m ago`;
      if (diff < 86400) return `${Math.floor(diff / 3600)}h ago`;
      return new Date(ts).toLocaleDateString();
    },
    toggleSingleClick() {
      mutations.updateCurrentUser({ singleClick: !state.user.singleClick });
    },
    toggleDarkMode() {
      mutations.toggleDarkMode();
    },
    logout: auth.logout,
    goToSettings() {
      this.$router.push('/settings');
    },
    closeComments() {
      state.commentsPanel.visible = false;
    },
    closeVersions() {
      state.versionsDrawer.visible = false;
    },
    showSaveBeforeExitPrompt(onConfirmAction) {
      mutations.showPrompt({
        name: "SaveBeforeExit",
        pinned: true,
        confirm: async () => {
          // Save and exit - trigger the save action
          // If save fails, this will throw and be caught by SaveBeforeExit component
          await this.save();
          mutations.setEditorDirty(false);
          onConfirmAction();
        },
        discard: () => {
          // Discard changes and exit
          mutations.setEditorDirty(false);
          onConfirmAction();
        },
        cancel: () => {
          // Keep editing - do nothing
        },
      });
    },
  },
};
</script>

<style scoped>
header button:hover {
  box-shadow: unset !important;
  -webkit-box-shadow: unset !important;
}

/* ── Right-side user area ── */
.hdr-right {
  display: flex;
  align-items: center;
  gap: 0.2em;
  padding-right: 0.25em;
  flex-shrink: 0;
  margin-left: auto;
}

.hdr-btn {
  display: flex;
  align-items: center;
  justify-content: center;
  width: 2.2em;
  height: 2.2em;
  border-radius: 8px;
  border: none;
  background: transparent;
  color: var(--textPrimary, #546e7a);
  cursor: pointer;
  transition: background 0.15s;
  flex-shrink: 0;
}

.hdr-btn i { font-size: 1.2em; padding: 0; }
.hdr-btn:hover { background: rgba(0,0,0,0.08); box-shadow: none !important; transform: none !important; }
.hdr-btn.active { background: var(--primaryColor); color: #fff; }
.dark-mode-header .hdr-btn { color: rgba(255,255,255,0.75); }
.dark-mode-header .hdr-btn:hover { background: rgba(255,255,255,0.1); }
.dark-mode-header .hdr-btn.active { color: #fff; }

.hdr-user-chip {
  display: flex;
  align-items: center;
  gap: 0.45em;
  padding: 0.2em 0.7em 0.2em 0.2em;
  border-radius: 20px;
  cursor: pointer;
  background: rgba(0,0,0,0.06);
  transition: background 0.15s;
  height: 2.2em;
  flex-shrink: 0;
}
.hdr-user-chip:hover { background: rgba(0,0,0,0.12); box-shadow: none !important; transform: none !important; }
.dark-mode-header .hdr-user-chip { background: rgba(255,255,255,0.1); }
.dark-mode-header .hdr-user-chip:hover { background: rgba(255,255,255,0.18); }

.hdr-avatar {
  width: 1.65em;
  height: 1.65em;
  border-radius: 50%;
  background: var(--primaryColor);
  color: #fff;
  display: flex;
  align-items: center;
  justify-content: center;
  font-weight: 700;
  font-size: 0.85em;
  flex-shrink: 0;
  user-select: none;
}

.hdr-username {
  font-size: 0.82em;
  font-weight: 500;
  white-space: nowrap;
  color: var(--textPrimary, #333);
  max-width: 8em;
  overflow: hidden;
  text-overflow: ellipsis;
}
.dark-mode-header .hdr-username { color: rgba(255,255,255,0.9); }

/* Quick upload accent */
.hdr-upload-btn { color: var(--primaryColor) !important; }
.dark-mode-header .hdr-upload-btn { color: var(--primaryColor) !important; }

/* ── Notification bell ── */
.hdr-notif-wrap {
  position: relative;
}
.hdr-notif-btn {
  position: relative;
}
.hdr-notif-badge {
  position: absolute;
  top: 2px;
  right: 2px;
  background: #f44336;
  color: #fff;
  font-size: 0.6rem;
  font-weight: 700;
  min-width: 16px;
  height: 16px;
  border-radius: 8px;
  display: flex;
  align-items: center;
  justify-content: center;
  padding: 0 3px;
  pointer-events: none;
  line-height: 1;
}
.hdr-notif-panel {
  position: absolute;
  top: calc(100% + 8px);
  right: 0;
  width: 320px;
  max-height: 400px;
  background: var(--surfacePrimary, #1e1e1e);
  border: 1px solid var(--divider, rgba(255,255,255,0.1));
  border-radius: 10px;
  box-shadow: 0 8px 32px rgba(0,0,0,0.35);
  z-index: 9000;
  overflow: hidden;
  display: flex;
  flex-direction: column;
}
.hdr-notif-header {
  display: flex;
  align-items: center;
  justify-content: space-between;
  padding: 0.75em 1em;
  border-bottom: 1px solid var(--divider);
  font-size: 0.85rem;
  font-weight: 600;
  color: var(--textPrimary);
}
.hdr-notif-clear {
  background: none;
  border: none;
  cursor: pointer;
  font-size: 0.75rem;
  color: var(--primaryColor, #2196f3);
  padding: 0;
}
.hdr-notif-clear:hover { text-decoration: underline; }
.hdr-notif-empty {
  display: flex;
  flex-direction: column;
  align-items: center;
  gap: 0.5em;
  padding: 2em;
  color: var(--textSecondary);
  font-size: 0.85rem;
}
.hdr-notif-empty i { font-size: 2rem; opacity: 0.4; }
.hdr-notif-list {
  overflow-y: auto;
  flex: 1;
}
.hdr-notif-item {
  display: flex;
  align-items: flex-start;
  gap: 0.7em;
  padding: 0.65em 1em;
  border-bottom: 1px solid var(--divider);
  transition: background 0.15s;
}
.hdr-notif-item:last-child { border-bottom: none; }
.hdr-notif-item:hover { background: var(--surfaceSecondary, rgba(255,255,255,0.04)); }
.hdr-notif-icon {
  font-size: 1.1rem;
  flex-shrink: 0;
  margin-top: 1px;
}
.hdr-notif-item--success .hdr-notif-icon { color: #4caf50; }
.hdr-notif-item--error .hdr-notif-icon { color: #f44336; }
.hdr-notif-item--warning .hdr-notif-icon { color: #ff9800; }
.hdr-notif-item--info .hdr-notif-icon { color: #2196f3; }
.hdr-notif-body {
  display: flex;
  flex-direction: column;
  gap: 0.15em;
  min-width: 0;
}
.hdr-notif-msg {
  font-size: 0.82rem;
  color: var(--textPrimary);
  line-height: 1.4;
  word-break: break-word;
}
.hdr-notif-time {
  font-size: 0.72rem;
  color: var(--textSecondary);
}

/* ── Keyboard Shortcuts Modal ── */
.ks-overlay {
  position: fixed;
  inset: 0;
  background: rgba(0,0,0,0.45);
  z-index: 9999;
  display: flex;
  align-items: center;
  justify-content: center;
  backdrop-filter: blur(2px);
}

.ks-modal {
  background: var(--surfacePrimary, #fff);
  border: 1px solid var(--divider);
  border-radius: 14px;
  width: min(560px, 94vw);
  max-height: 80vh;
  overflow-y: auto;
  box-shadow: 0 20px 60px rgba(0,0,0,0.25);
  color: var(--textPrimary);
}

.ks-header {
  display: flex;
  align-items: center;
  justify-content: space-between;
  padding: 1.1em 1.4em 0.9em;
  border-bottom: 1px solid var(--divider);
}

.ks-title {
  font-size: 1em;
  font-weight: 700;
}

.ks-close {
  background: none;
  border: none;
  cursor: pointer;
  color: var(--textSecondary);
  display: flex;
  align-items: center;
  padding: 0.2em;
  border-radius: 6px;
}
.ks-close:hover { background: var(--surfaceSecondary, rgba(0,0,0,0.06)); box-shadow: none !important; transform: none !important; }

.ks-body {
  padding: 1em 1.4em 1.4em;
  display: grid;
  grid-template-columns: repeat(auto-fill, minmax(200px, 1fr));
  gap: 1.2em 2em;
}

.ks-section-title {
  font-size: 0.72em;
  font-weight: 700;
  text-transform: uppercase;
  letter-spacing: 0.08em;
  color: var(--textSecondary);
  margin-bottom: 0.55em;
}

.ks-row {
  display: flex;
  align-items: center;
  gap: 0.3em;
  font-size: 0.82em;
  margin-bottom: 0.4em;
}

.ks-row span {
  margin-left: 0.3em;
  color: var(--textSecondary);
}

kbd {
  display: inline-flex;
  align-items: center;
  justify-content: center;
  min-width: 1.6em;
  padding: 0.15em 0.4em;
  background: var(--surfaceSecondary, rgba(0,0,0,0.06));
  border: 1px solid var(--divider);
  border-radius: 5px;
  font-family: inherit;
  font-size: 0.85em;
  font-weight: 600;
  color: var(--textPrimary);
  box-shadow: 0 1px 2px rgba(0,0,0,0.12);
}
header {
  background-color: rgb(37 49 55 / 5%) !important;
}
/* Header with backdrop-filter support */
@supports (backdrop-filter: none) {
  header {
    backdrop-filter: blur(16px) invert(0.1);
  }
  .dark-mode-header {
    background-color: rgb(37 49 55 / 33%) !important;
  }
}

.search-bar-container {
  display: flex;
  align-items: center;
  background-color: rgba(100, 100, 100, 0.2);
  border-radius: 1em;
  padding: 0.5em 0.75em;
  transition: background-color 0.2s ease;
  gap: 0.5em;
  min-width: 35em;
  max-width: 300px;
  flex: 1;
  height: 3em;
  box-sizing: border-box;
}

/* prevent open search if a prompt is open */
.search-bar-container.disabled {
  opacity: 0.5;
  cursor: not-allowed;
}

.search-bar-container.disabled #search-bar-input {
  pointer-events: none;
}

@media (max-width: 768px) {
  .search-bar-container {
    min-width: unset;
    max-width: 60%;
  }
}

.search-bar-container:hover {
  background-color: rgba(100, 100, 100, 0.3);
}

.search-bar-container .material-icons {
  font-size: 1.25em;
  user-select: none;
}

#search-bar-input {
  background: transparent;
  border: none;
  outline: none;
  color: rgba(255, 255, 255, 0.9);
  width: 100%;
  font-size: 0.95em;
  user-select: none;
}

#search-bar-input::placeholder {
  color: gray;
}


.dark-mode-header .search-bar-container {
  background-color: rgba(100, 100, 100, 0.2);
}

.dark-mode-header .search-bar-container:hover {
  background-color: rgba(255, 255, 255, 0.15);
}
</style>