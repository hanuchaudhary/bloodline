// Read-only views of other programs: SQLite queries, open files and working directories.
#include <libproc.h>
#include <sqlite3.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/stat.h>
#include <sys/sysctl.h>

static int64_t append(uint8_t *out, size_t cap, size_t *len, const char *text, size_t n) {
    if (n + 1 > cap - *len) return 0;
    memcpy(out + *len, text, n);
    out[*len + n] = '\n';
    *len += n + 1;
    return 1;
}

// Writes the first column of every row as one line. Returns the bytes written, or a negative SQLite code.
// `readonly_shm` keeps SQLite from writing even to the -shm file. Without that file nobody has the
// database open in WAL mode, and `immutable` keeps SQLite from creating one.
int64_t notch_ro_query(const uint8_t *path, size_t path_len, const uint8_t *sql, size_t sql_len, uint8_t *out, size_t cap) {
    char *name = malloc(path_len + 5);
    char *uri = malloc(path_len * 3 + 64);
    if (!name || !uri) { free(name); free(uri); return -SQLITE_NOMEM; }
    memcpy(name, path, path_len);
    memcpy(name + path_len, "-shm", 5);
    struct stat st;
    int shared = stat(name, &st) == 0;
    char *u = uri + sprintf(uri, "file:");
    for (size_t i = 0; i < path_len; i++) {
        uint8_t c = path[i];
        if (c == '%' || c == '?' || c == '#') u += sprintf(u, "%%%02x", c);
        else *u++ = (char)c;
    }
    strcpy(u, shared ? "?mode=ro&readonly_shm=1" : "?mode=ro&immutable=1");

    sqlite3 *db = NULL;
    sqlite3_stmt *stmt = NULL;
    size_t len = 0;
    int rc = sqlite3_open_v2(uri, &db, SQLITE_OPEN_READONLY | SQLITE_OPEN_URI | SQLITE_OPEN_NOMUTEX, NULL);
    if (rc == SQLITE_OK) {
        sqlite3_busy_timeout(db, 20);
        rc = sqlite3_prepare_v2(db, (const char *)sql, (int)sql_len, &stmt, NULL);
    }
    if (rc == SQLITE_OK) {
        while ((rc = sqlite3_step(stmt)) == SQLITE_ROW) {
            const char *text = (const char *)sqlite3_column_text(stmt, 0);
            if (text && !append(out, cap, &len, text, (size_t)sqlite3_column_bytes(stmt, 0))) { rc = SQLITE_DONE; break; }
        }
    }
    sqlite3_finalize(stmt);
    sqlite3_close(db);
    free(name);
    free(uri);
    return rc == SQLITE_DONE ? (int64_t)len : -(int64_t)rc;
}

// Paths `pid` has open that contain `part`, one per line.
int64_t notch_ro_open_files(uint32_t pid, const uint8_t *part, size_t part_len, uint8_t *out, size_t cap) {
    char want[256];
    if (part_len >= sizeof want) return -1;
    memcpy(want, part, part_len);
    want[part_len] = 0;
    int size = proc_pidinfo((int)pid, PROC_PIDLISTFDS, 0, NULL, 0);
    if (size <= 0) return -1;
    size += 32 * (int)PROC_PIDLISTFD_SIZE;
    struct proc_fdinfo *fds = malloc((size_t)size);
    if (!fds) return -1;
    int got = proc_pidinfo((int)pid, PROC_PIDLISTFDS, 0, fds, size);
    size_t len = 0;
    for (int i = 0; i < got / (int)PROC_PIDLISTFD_SIZE; i++) {
        struct vnode_fdinfowithpath info;
        if (fds[i].proc_fdtype != PROX_FDTYPE_VNODE) continue;
        if (proc_pidfdinfo((int)pid, fds[i].proc_fd, PROC_PIDFDVNODEPATHINFO, &info, sizeof info) < (int)sizeof info) continue;
        const char *path = info.pvip.vip_path;
        if (strstr(path, want) && !append(out, cap, &len, path, strlen(path))) break;
    }
    free(fds);
    return (int64_t)len;
}

// Working directory of `pid`.
int64_t notch_ro_cwd(uint32_t pid, uint8_t *out, size_t cap) {
    struct proc_vnodepathinfo info;
    size_t len = 0;
    if (proc_pidinfo((int)pid, PROC_PIDVNODEPATHINFO, 0, &info, sizeof info) < (int)sizeof info) return -1;
    append(out, cap, &len, info.pvi_cdir.vip_path, strlen(info.pvi_cdir.vip_path));
    return (int64_t)len;
}

// The script a Node or Bun process runs, such as `/opt/homebrew/bin/gemini`.
static bool script_path(int pid, char *out, size_t cap) {
    static _Thread_local char buf[1 << 18];
    int mib[3] = {CTL_KERN, KERN_PROCARGS2, pid};
    size_t len = sizeof buf;
    if (sysctl(mib, 3, buf, &len, NULL, 0) != 0 || len <= sizeof(int)) return false;
    int argc;
    memcpy(&argc, buf, sizeof argc);
    char *p = buf + sizeof argc, *end = buf + len;
    p += strnlen(p, (size_t)(end - p));             // Executable path
    while (p < end && !*p) p++;
    for (int i = 0; i < argc && p < end; i++) {
        size_t n = strnlen(p, (size_t)(end - p));
        if (i > 0 && n > 0 && p[0] != '-') {        // First argument that is not an option
            if (n >= cap || memchr(p, '\n', n)) return false;
            memcpy(out, p, n);
            out[n] = 0;
            return true;
        }
        p += n + 1;
    }
    return false;
}

// Unix milliseconds when `pid` started, 0 when unknown.
uint64_t notch_ro_started(uint32_t pid) {
    struct proc_bsdinfo b;
    if (proc_pidinfo((int)pid, PROC_PIDTBSDINFO, 0, &b, sizeof b) < (int)sizeof b) return 0;
    return b.pbi_start_tvsec * 1000 + b.pbi_start_tvusec / 1000;
}

// Name of a terminal device, such as `ttys003`. `devname_r` may search all of /dev, so it only runs when the usual name is wrong.
static void tty_name(dev_t dev, char *out, size_t cap) {
    char path[32];
    struct stat st;
    snprintf(path, sizeof path, "/dev/ttys%03d", minor(dev));
    if (stat(path, &st) == 0 && st.st_rdev == dev) snprintf(out, cap, "%s", path + 5);
    else devname_r(dev, S_IFCHR, out, (int)cap);
}

// One line per process: pid, parent pid, terminal or `-`, path. Replaces running `ps`.
int64_t notch_ro_procs(uint8_t *out, size_t cap) {
    // Unlike `proc_pidinfo`, this also gives the terminal of root's processes, such as the `login` above a shell.
    int mib[3] = {CTL_KERN, KERN_PROC, KERN_PROC_ALL};
    size_t size = 0;
    if (sysctl(mib, 3, NULL, &size, NULL, 0) != 0) return -1;
    size += 64 * sizeof(struct kinfo_proc);
    struct kinfo_proc *all = malloc(size);
    if (!all) return -1;
    if (sysctl(mib, 3, all, &size, NULL, 0) != 0) { free(all); return -1; }
    size_t len = 0;
    dev_t last = NODEV;
    char tty[32] = "-";
    for (size_t i = 0; i < size / sizeof *all; i++) {
        pid_t pid = all[i].kp_proc.p_pid;
        if (pid <= 0) continue;                     // The kernel
        dev_t dev = all[i].kp_eproc.e_tdev;
        if (dev != NODEV && dev != last) {
            tty_name(dev, tty, sizeof tty);
            last = dev;
        }
        char path[PROC_PIDPATHINFO_MAXSIZE], line[sizeof path + 80];
        if (proc_pidpath(pid, path, sizeof path) <= 0) snprintf(path, sizeof path, "%s", all[i].kp_proc.p_comm);
        const char *name = strrchr(path, '/');
        name = name ? name + 1 : path;
        if (!strcmp(name, "node") || !strcmp(name, "bun")) script_path(pid, path, sizeof path);
        int got = snprintf(line, sizeof line, "%d %d %s %s", pid, all[i].kp_eproc.e_ppid, dev != NODEV && tty[0] ? tty : "-", path);
        if (got <= 0 || strchr(path, '\n') || !append(out, cap, &len, line, (size_t)got)) continue;
    }
    free(all);
    return (int64_t)len;
}
