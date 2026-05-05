package http

import (
	"encoding/json"
	"fmt"
	"net/http"
	"strconv"

	"github.com/gtsteffaniak/filebrowser/backend/adapters/fs/files"
	"github.com/gtsteffaniak/filebrowser/backend/common/utils"
	"github.com/gtsteffaniak/filebrowser/backend/database/activity"
)

// defaultStorageQuota is the per-user storage limit when StorageQuota == 0 (1 GB).
const defaultStorageQuota int64 = 1 << 30

// AdminUserInfo is the response shape for admin user list.
type AdminUserInfo struct {
	ID           uint   `json:"id"`
	Username     string `json:"username"`
	Email        string `json:"email"`
	IsAdmin      bool   `json:"isAdmin"`
	StorageQuota int64  `json:"storageQuota"`
	StorageUsed  int64  `json:"storageUsed"`
}

// adminUsersHandler returns all users with their storage stats.
// @Summary Admin: list users
// @Tags Admin
// @Produce json
// @Success 200 {array} AdminUserInfo
// @Failure 403 {object} map[string]string
// @Router /api/admin/users [get]
func adminUsersHandler(w http.ResponseWriter, r *http.Request, d *requestContext) (int, error) {
	if !d.user.Permissions.Admin {
		return http.StatusForbidden, fmt.Errorf("admin access required")
	}
	allUsers, err := store.Users.Gets()
	if err != nil {
		return http.StatusInternalServerError, err
	}

	const defaultQuota = defaultStorageQuota
	result := make([]AdminUserInfo, 0, len(allUsers))
	for _, u := range allUsers {
		quota := u.StorageQuota
		if quota <= 0 {
			quota = defaultQuota
		}
		info := AdminUserInfo{
			ID:           u.ID,
			Username:     u.Username,
			Email:        u.Email,
			IsAdmin:      u.Permissions.Admin,
			StorageQuota: quota,
			StorageUsed:  files.GetUserDiskUsage(u),
		}
		result = append(result, info)
	}
	return renderJSON(w, r, result)
}

// adminUpdateQuotaRequest is the body for updating a user's storage quota.
type adminUpdateQuotaRequest struct {
	StorageQuota int64 `json:"storageQuota"`
}

// adminUpdateQuotaHandler updates the storage quota for a user.
// @Summary Admin: update user quota
// @Tags Admin
// @Accept json
// @Produce json
// @Param id path int true "User ID"
// @Success 200
// @Failure 400 {object} map[string]string
// @Failure 403 {object} map[string]string
// @Router /api/admin/users/{id}/quota [put]
func adminUpdateQuotaHandler(w http.ResponseWriter, r *http.Request, d *requestContext) (int, error) {
	if !d.user.Permissions.Admin {
		return http.StatusForbidden, fmt.Errorf("admin access required")
	}
	idStr := r.URL.Query().Get("id")
	id, err := strconv.ParseUint(idStr, 10, 64)
	if err != nil {
		return http.StatusBadRequest, fmt.Errorf("invalid user id")
	}
	target, err := store.Users.Get(uint(id))
	if err != nil {
		return http.StatusNotFound, fmt.Errorf("user not found")
	}

	var req adminUpdateQuotaRequest
	if decodeErr := json.NewDecoder(r.Body).Decode(&req); decodeErr != nil {
		return http.StatusBadRequest, decodeErr
	}
	if req.StorageQuota < 0 {
		return http.StatusBadRequest, fmt.Errorf("storageQuota must be >= 0")
	}
	target.StorageQuota = req.StorageQuota
	if updateErr := store.Users.Update(target, true, "StorageQuota"); updateErr != nil {
		return http.StatusInternalServerError, updateErr
	}
	return http.StatusOK, nil
}

// storageInfoHandler returns storage quota and used bytes for the current user.
// @Summary Storage info for current user
// @Tags Admin
// @Produce json
// @Success 200 {object} map[string]int64
// @Router /api/admin/storage [get]
func storageInfoHandler(w http.ResponseWriter, r *http.Request, d *requestContext) (int, error) {
	const defaultQuota = defaultStorageQuota
	quota := d.user.StorageQuota
	if quota <= 0 {
		quota = defaultQuota
	}
	used := files.GetUserDiskUsage(d.user)
	return renderJSON(w, r, map[string]int64{
		"quota": quota,
		"used":  used,
	})
}

// adminSetRoleRequest is the body for promoting/demoting a user.
type adminSetRoleRequest struct {
	IsAdmin bool `json:"isAdmin"`
}

// adminSetRoleHandler promotes or demotes a user to/from admin.
// @Summary Admin: set user role
// @Tags Admin
// @Accept json
// @Param id query int true "User ID"
// @Success 204
// @Failure 400 {object} map[string]string
// @Failure 403 {object} map[string]string
// @Router /api/admin/users/role [put]
func adminSetRoleHandler(w http.ResponseWriter, r *http.Request, d *requestContext) (int, error) {
	idStr := r.URL.Query().Get("id")
	id, err := strconv.ParseUint(idStr, 10, 64)
	if err != nil {
		return http.StatusBadRequest, fmt.Errorf("invalid user id")
	}
	if uint(id) == d.user.ID {
		return http.StatusForbidden, fmt.Errorf("cannot change your own role")
	}
	target, err := store.Users.Get(uint(id))
	if err != nil {
		return http.StatusNotFound, fmt.Errorf("user not found")
	}
	var req adminSetRoleRequest
	if decodeErr := json.NewDecoder(r.Body).Decode(&req); decodeErr != nil {
		return http.StatusBadRequest, decodeErr
	}
	target.Permissions.Admin = req.IsAdmin
	if updateErr := store.Users.Update(target, true, "Permissions"); updateErr != nil {
		return http.StatusInternalServerError, updateErr
	}
	return http.StatusNoContent, nil
}

// adminDeleteUserRequest is the body for deleting a user with password verification.
type adminDeleteUserRequest struct {
	Password string `json:"password"`
}

// adminDeleteUserHandler verifies the admin's password then deletes the target user.
// @Summary Admin: delete user
// @Tags Admin
// @Accept json
// @Param id query int true "User ID to delete"
// @Success 200
// @Failure 400 {object} map[string]string
// @Failure 401 {object} map[string]string
// @Failure 403 {object} map[string]string
// @Router /api/admin/users [delete]
func adminDeleteUserHandler(w http.ResponseWriter, r *http.Request, d *requestContext) (int, error) {
	idStr := r.URL.Query().Get("id")
	id, err := strconv.ParseUint(idStr, 10, 64)
	if err != nil {
		return http.StatusBadRequest, fmt.Errorf("invalid user id")
	}
	if uint(id) == d.user.ID {
		return http.StatusForbidden, fmt.Errorf("cannot delete your own account")
	}
	var req adminDeleteUserRequest
	if decodeErr := json.NewDecoder(r.Body).Decode(&req); decodeErr != nil {
		return http.StatusBadRequest, decodeErr
	}
	if checkErr := utils.CheckPwd(req.Password, d.user.Password); checkErr != nil {
		return http.StatusUnauthorized, fmt.Errorf("incorrect password")
	}
	if deleteErr := store.Users.Delete(uint(id)); deleteErr != nil {
		return errToStatus(deleteErr), deleteErr
	}
	return http.StatusOK, nil
}

// adminActivityHandler returns activity events.
// @Summary Admin: activity log
// @Tags Admin
// @Produce json
// @Param limit query int false "Max events to return (default 500)"
// @Param from  query int false "Unix timestamp lower bound"
// @Param to    query int false "Unix timestamp upper bound"
// @Success 200 {array} activity.Event
// @Failure 403 {object} map[string]string
// @Router /api/admin/activity [get]
func adminActivityHandler(w http.ResponseWriter, r *http.Request, d *requestContext) (int, error) {
	if !d.user.Permissions.Admin {
		return http.StatusForbidden, fmt.Errorf("admin access required")
	}
	limit := 500
	if l := r.URL.Query().Get("limit"); l != "" {
		if parsed, err := strconv.Atoi(l); err == nil && parsed > 0 {
			limit = parsed
		}
	}

	fromStr := r.URL.Query().Get("from")
	toStr := r.URL.Query().Get("to")

	var events []activity.Event
	var err error
	if fromStr != "" && toStr != "" {
		from, _ := strconv.ParseInt(fromStr, 10, 64)
		to, _ := strconv.ParseInt(toStr, 10, 64)
		events, err = activity.GetRange(from, to, limit)
	} else {
		events, err = activity.GetAll(limit)
	}
	if err != nil {
		return http.StatusInternalServerError, err
	}
	return renderJSON(w, r, events)
}
