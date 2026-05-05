<template>
  <div class="admin-console">
    <h1 class="admin-title">Admin Console</h1>

    <!-- Storage quota summary bar -->
    <div class="admin-section">
      <h2>Users &amp; Storage</h2>
      <table class="admin-table" v-if="users.length">
        <thead>
          <tr>
            <th>Username</th>
            <th>Email</th>
            <th>Role</th>
            <th>Storage Used</th>
            <th>Quota</th>
            <th>Actions</th>
          </tr>
        </thead>
        <tbody>
          <tr
            v-for="u in users"
            :key="u.id"
            @click="selectUser(u)"
            :class="{ selected: selectedUser && selectedUser.id === u.id }"
          >
            <td>{{ u.username }}</td>
            <td>{{ u.email || '—' }}</td>
            <td>
              <span :class="['role-badge', u.isAdmin ? 'admin' : 'user']">
                {{ u.isAdmin ? 'Admin' : 'User' }}
              </span>
            </td>
            <td>{{ formatBytes(u.storageUsed) }}</td>
            <td>
              <div class="quota-bar-wrap">
                <div class="quota-bar">
                  <div
                    class="quota-fill"
                    :style="{ width: quotaPct(u) + '%' }"
                    :class="{ warn: quotaPct(u) > 80, danger: quotaPct(u) > 95 }"
                  ></div>
                </div>
                <span class="quota-label">{{ formatBytes(u.storageQuota) }}</span>
              </div>
            </td>
            <td @click.stop>
              <button class="btn-sm" @click="openQuotaDialog(u)">Extend</button>
            </td>
          </tr>
        </tbody>
      </table>
      <p v-else-if="usersLoading">Loading users…</p>
      <p v-else>No users found.</p>
    </div>

    <!-- User detail panel -->
    <div class="admin-section user-detail" v-if="selectedUser">
      <h2>{{ selectedUser.username }} — Details</h2>
      <dl class="detail-grid">
        <dt>Email</dt><dd>{{ selectedUser.email || '—' }}</dd>
        <dt>Role</dt><dd>{{ selectedUser.isAdmin ? 'Admin' : 'User' }}</dd>
        <dt>Used</dt><dd>{{ formatBytes(selectedUser.storageUsed) }}</dd>
        <dt>Quota</dt><dd>{{ formatBytes(selectedUser.storageQuota) }}</dd>
        <dt>Usage</dt><dd>{{ quotaPct(selectedUser).toFixed(1) }}%</dd>
      </dl>
      <div class="user-actions" v-if="!isSelf">
        <button class="btn-action promote" @click="toggleRole">
          {{ selectedUser.isAdmin ? 'Demote to User' : 'Promote to Admin' }}
        </button>
        <button class="btn-action delete" @click="openDeleteDialog">Delete User</button>
      </div>
      <p class="self-note" v-else>You cannot modify your own account here.</p>
      <p v-if="roleError" class="error-text">{{ roleError }}</p>
    </div>

    <!-- Activity graph -->
    <div class="admin-section">
      <h2>Activity</h2>
      <div class="activity-controls">
        <button
          v-for="range in dateRanges"
          :key="range.label"
          :class="['btn-range', { active: activeRange === range.label }]"
          @click="setRange(range)"
        >{{ range.label }}</button>
      </div>

      <div class="activity-chart" v-if="chartData.length">
        <div
          v-for="bucket in chartData"
          :key="bucket.date"
          class="chart-col"
          :title="bucket.date + ': ' + bucket.count + ' events'"
        >
          <div
            class="chart-bar"
            :style="{ height: barHeight(bucket.count) + 'px' }"
          ></div>
          <span class="chart-label">{{ bucket.shortDate }}</span>
        </div>
      </div>
      <p v-else-if="activityLoading">Loading activity…</p>
      <p v-else>No activity in this range.</p>

      <!-- Recent events table -->
      <table class="admin-table event-table" v-if="recentEvents.length">
        <thead>
          <tr>
            <th>Time</th>
            <th>User</th>
            <th>Event</th>
            <th>Path</th>
            <th>Size</th>
          </tr>
        </thead>
        <tbody>
          <tr v-for="ev in recentEvents.slice(0, 50)" :key="ev.id">
            <td>{{ formatTime(ev.timestamp) }}</td>
            <td>{{ ev.username }}</td>
            <td><span :class="['event-badge', ev.type]">{{ ev.type }}</span></td>
            <td class="path-cell">{{ ev.path || '—' }}</td>
            <td>{{ ev.size > 0 ? formatBytes(ev.size) : '—' }}</td>
          </tr>
        </tbody>
      </table>
    </div>

    <!-- Delete user confirmation dialog -->
    <div class="modal-overlay" v-if="deleteDialog.open" @click.self="closeDeleteDialog">
      <div class="modal-card">
        <h3>Delete {{ deleteDialog.user?.username }}?</h3>
        <p class="warn-text">This action is permanent and cannot be undone.</p>
        <label>
          Your admin password
          <input
            type="password"
            v-model="deleteDialog.password"
            class="neon-input"
            placeholder="Enter your password to confirm"
            @keyup.enter="confirmDelete"
          />
        </label>
        <div class="modal-actions">
          <button class="button danger" @click="confirmDelete" :disabled="deleteDialog.loading">
            {{ deleteDialog.loading ? 'Deleting…' : 'Delete' }}
          </button>
          <button class="button secondary" @click="closeDeleteDialog">Cancel</button>
        </div>
        <p v-if="deleteDialog.error" class="error-text">{{ deleteDialog.error }}</p>
      </div>
    </div>

    <!-- Extend quota dialog -->
    <div class="modal-overlay" v-if="quotaDialog.open" @click.self="quotaDialog.open = false">
      <div class="modal-card">
        <h3>Extend Quota for {{ quotaDialog.user?.username }}</h3>
        <label>
          New quota (GB)
          <input type="number" min="1" v-model.number="quotaDialog.gb" class="neon-input" />
        </label>
        <div class="modal-actions">
          <button class="button" @click="saveQuota">Save</button>
          <button class="button secondary" @click="quotaDialog.open = false">Cancel</button>
        </div>
        <p v-if="quotaDialog.error" class="error-text">{{ quotaDialog.error }}</p>
      </div>
    </div>
  </div>
</template>

<script>
import { getAdminUsers, getActivity, updateUserQuota, setUserRole, deleteUser } from "@/api/admin";
import { state } from "@/store";

const DAY = 86400;

export default {
  name: "AdminConsole",
  data() {
    return {
      users: [],
      usersLoading: false,
      selectedUser: null,
      recentEvents: [],
      chartData: [],
      activityLoading: false,
      activeRange: "7d",
      dateRanges: [
        { label: "24h", seconds: DAY },
        { label: "7d",  seconds: 7 * DAY },
        { label: "30d", seconds: 30 * DAY },
        { label: "90d", seconds: 90 * DAY },
      ],
      quotaDialog: {
        open: false,
        user: null,
        gb: 1,
        error: "",
      },
      deleteDialog: {
        open: false,
        user: null,
        password: "",
        loading: false,
        error: "",
      },
      roleError: "",
    };
  },
  computed: {
    isSelf() {
      if (!this.selectedUser || !state.user) return false;
      return this.selectedUser.id === state.user.id ||
             this.selectedUser.username === state.user.username;
    },
  },
  async mounted() {
    await this.loadUsers();
    await this.loadActivity({ label: "7d", seconds: 7 * DAY });
  },
  methods: {
    async loadUsers() {
      this.usersLoading = true;
      try {
        this.users = await getAdminUsers();
      } catch (e) {
        console.error("Failed to load admin users", e);
      } finally {
        this.usersLoading = false;
      }
    },
    async loadActivity(range) {
      this.activityLoading = true;
      const now = Math.floor(Date.now() / 1000);
      const from = now - range.seconds;
      try {
        const events = await getActivity({ from, to: now, limit: 1000 });
        this.recentEvents = events || [];
        this.chartData = this.buildChart(events || [], range.seconds);
      } catch (e) {
        console.error("Failed to load activity", e);
        this.recentEvents = [];
        this.chartData = [];
      } finally {
        this.activityLoading = false;
      }
    },
    buildChart(events, rangeSeconds) {
      const now = Math.floor(Date.now() / 1000);
      const bucketCount = rangeSeconds <= DAY ? 24 : Math.min(rangeSeconds / DAY, 30);
      const bucketSize = rangeSeconds / bucketCount;
      const buckets = [];
      for (let i = 0; i < bucketCount; i++) {
        const start = now - rangeSeconds + i * bucketSize;
        const end = start + bucketSize;
        const d = new Date(start * 1000);
        buckets.push({
          date: d.toLocaleDateString(),
          shortDate: rangeSeconds <= DAY
            ? d.getHours() + "h"
            : d.toLocaleDateString(undefined, { month: "short", day: "numeric" }),
          count: events.filter(e => e.timestamp >= start && e.timestamp < end).length,
        });
      }
      return buckets;
    },
    barHeight(count) {
      const max = Math.max(...this.chartData.map(b => b.count), 1);
      return Math.max(4, (count / max) * 120);
    },
    quotaPct(u) {
      if (!u.storageQuota) return 0;
      return Math.min(100, (u.storageUsed / u.storageQuota) * 100);
    },
    selectUser(u) {
      this.selectedUser = this.selectedUser?.id === u.id ? null : u;
    },
    openQuotaDialog(u) {
      this.quotaDialog = {
        open: true,
        user: u,
        gb: Math.ceil(u.storageQuota / (1 << 30)),
        error: "",
      };
    },
    async toggleRole() {
      this.roleError = "";
      const newRole = !this.selectedUser.isAdmin;
      try {
        await setUserRole(this.selectedUser.id, newRole);
        await this.loadUsers();
        // keep the updated user selected
        this.selectedUser = this.users.find(u => u.id === this.selectedUser.id) || null;
      } catch (e) {
        this.roleError = e.message || "Failed to update role";
      }
    },
    openDeleteDialog() {
      this.deleteDialog = { open: true, user: this.selectedUser, password: "", loading: false, error: "" };
    },
    closeDeleteDialog() {
      this.deleteDialog = { open: false, user: null, password: "", loading: false, error: "" };
    },
    async confirmDelete() {
      if (!this.deleteDialog.password) {
        this.deleteDialog.error = "Password is required";
        return;
      }
      this.deleteDialog.loading = true;
      this.deleteDialog.error = "";
      try {
        await deleteUser(this.deleteDialog.user.id, this.deleteDialog.password);
        this.closeDeleteDialog();
        this.selectedUser = null;
        await this.loadUsers();
      } catch (e) {
        this.deleteDialog.error = e.message || "Failed to delete user";
      } finally {
        this.deleteDialog.loading = false;
      }
    },
    async saveQuota() {
      const bytes = this.quotaDialog.gb * (1 << 30);
      try {
        await updateUserQuota(this.quotaDialog.user.id, bytes);
        this.quotaDialog.open = false;
        await this.loadUsers();
      } catch (e) {
        this.quotaDialog.error = e.message || "Failed to update quota";
      }
    },
    async setRange(range) {
      this.activeRange = range.label;
      await this.loadActivity(range);
    },
    formatBytes(b) {
      if (!b) return "0 B";
      const units = ["B", "KB", "MB", "GB", "TB"];
      let i = 0;
      let v = b;
      while (v >= 1024 && i < units.length - 1) { v /= 1024; i++; }
      return v.toFixed(1) + " " + units[i];
    },
    formatTime(ts) {
      if (!ts) return "—";
      return new Date(ts * 1000).toLocaleString();
    },
  },
};
</script>

<style scoped>
.admin-console {
  padding: 1.5em;
  max-width: 1100px;
  margin: 0 auto;
}
.admin-title {
  font-size: 1.6em;
  margin-bottom: 1em;
}
.admin-section {
  background: var(--surfaceSecondary, #1e2a35);
  border-radius: 10px;
  padding: 1.25em 1.5em;
  margin-bottom: 1.5em;
}
.admin-section h2 {
  margin-top: 0;
  margin-bottom: 0.8em;
  font-size: 1.1em;
}
.admin-table {
  width: 100%;
  border-collapse: collapse;
  font-size: 0.9em;
}
.admin-table th, .admin-table td {
  padding: 0.5em 0.75em;
  text-align: left;
  border-bottom: 1px solid var(--divider, #2e3c4a);
}
.admin-table tr:hover { background: var(--hover, rgba(255,255,255,0.04)); cursor: pointer; }
.admin-table tr.selected { background: var(--selected, rgba(0,120,255,0.12)); }
.role-badge {
  padding: 2px 8px;
  border-radius: 999px;
  font-size: 0.78em;
  font-weight: 600;
}
.role-badge.admin { background: #0066ff22; color: #4fa3ff; }
.role-badge.user  { background: #00cc6622; color: #4de8a0; }
.quota-bar-wrap { display: flex; align-items: center; gap: 0.5em; }
.quota-bar { flex: 1; height: 6px; background: #2e3c4a; border-radius: 3px; overflow: hidden; }
.quota-fill { height: 100%; background: #4fa3ff; border-radius: 3px; transition: width 0.3s; }
.quota-fill.warn { background: #f0a500; }
.quota-fill.danger { background: #e84040; }
.quota-label { font-size: 0.78em; white-space: nowrap; opacity: 0.7; }
.btn-sm { font-size: 0.8em; padding: 3px 10px; border-radius: 6px; cursor: pointer;
  background: var(--primary, #0078d4); color: #fff; border: none; }
.btn-sm:hover { opacity: 0.85; }

/* Detail panel */
.detail-grid { display: grid; grid-template-columns: 140px 1fr; gap: 0.4em 0.8em; margin: 0; }
.detail-grid dt { opacity: 0.6; font-size: 0.85em; }
.detail-grid dd { margin: 0; font-size: 0.9em; }

/* Activity */
.activity-controls { display: flex; gap: 0.5em; margin-bottom: 1em; }
.btn-range {
  padding: 4px 14px; border-radius: 6px; font-size: 0.85em; cursor: pointer;
  background: transparent; border: 1px solid var(--divider, #2e3c4a); color: inherit;
}
.btn-range.active { background: var(--primary, #0078d4); border-color: transparent; color: #fff; }
.activity-chart { display: flex; align-items: flex-end; gap: 2px; height: 140px; padding-bottom: 24px; overflow-x: auto; }
.chart-col { display: flex; flex-direction: column; align-items: center; min-width: 20px; }
.chart-bar { width: 16px; background: #4fa3ff; border-radius: 3px 3px 0 0; transition: height 0.3s; }
.chart-label { font-size: 0.65em; opacity: 0.6; margin-top: 4px; transform: rotate(-45deg); white-space: nowrap; }
.event-badge {
  padding: 1px 7px; border-radius: 999px; font-size: 0.75em; font-weight: 600; text-transform: capitalize;
}
.event-badge.upload   { background: #00cc6622; color: #4de8a0; }
.event-badge.download { background: #0066ff22; color: #4fa3ff; }
.event-badge.delete   { background: #e8404022; color: #ff7070; }
.event-badge.login    { background: #aa00ff22; color: #cc88ff; }
.path-cell { font-family: monospace; font-size: 0.82em; max-width: 260px;
  overflow: hidden; text-overflow: ellipsis; white-space: nowrap; }
.event-table th, .event-table td { padding: 0.35em 0.6em; }

/* Modal */
.modal-overlay { position: fixed; inset: 0; background: rgba(0,0,0,0.55); display: flex;
  align-items: center; justify-content: center; z-index: 999; }
.modal-card { background: var(--surfaceSecondary, #1e2a35); border-radius: 12px;
  padding: 1.5em 2em; min-width: 320px; }
.modal-card h3 { margin-top: 0; }
.modal-card label { display: flex; flex-direction: column; gap: 0.4em; margin-bottom: 1em; font-size: 0.9em; }
.modal-actions { display: flex; gap: 0.75em; }
.button { padding: 0.45em 1.2em; border-radius: 6px; cursor: pointer;
  background: var(--primary, #0078d4); color: #fff; border: none; }
.button.secondary { background: var(--divider, #2e3c4a); color: inherit; }
.error-text { color: #ff7070; font-size: 0.85em; margin-top: 0.5em; }
.neon-input { width: 100%; padding: 0.4em 0.6em; border-radius: 6px; border: 1px solid var(--divider, #2e3c4a);
  background: var(--surface, #141d24); color: inherit; font-size: 1em; }

/* User action buttons */
.user-actions { display: flex; gap: 0.75em; margin-top: 1em; }
.btn-action { padding: 0.4em 1.1em; border-radius: 6px; font-size: 0.875em;
  cursor: pointer; border: none; font-weight: 500; }
.btn-action.promote { background: #0066ff22; color: #4fa3ff; border: 1px solid #4fa3ff44; }
.btn-action.promote:hover { background: #0066ff44; }
.btn-action.delete { background: #e8404022; color: #ff7070; border: 1px solid #e8404044; }
.btn-action.delete:hover { background: #e8404044; }
.self-note { font-size: 0.82em; opacity: 0.5; margin-top: 0.75em; }
.warn-text { color: #f0a500; font-size: 0.85em; margin-bottom: 0.75em; }
.button.danger { background: #c0392b; color: #fff; }
.button.danger:hover { background: #e74c3c; }
.button.danger:disabled { opacity: 0.5; cursor: not-allowed; }
</style>
