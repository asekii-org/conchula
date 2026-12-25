/*
 * conchula: the command scripts call. Outside a session it runs conchula-service with the same arguments. Inside one
 * (CONCHULA_SESSION names the server's socket) it sends the arguments, pane, working directory and environment as one
 * line of JSON, hands the server its stdin, stdout and stderr, and exits with the status the server sends back. A
 * command for the pane that already shows the calling program runs in conchula-service too, on that program's terminal.
 */
#define _GNU_SOURCE
#include <errno.h>
#include <fcntl.h>
#include <limits.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/socket.h>
#include <sys/un.h>
#include <unistd.h>
#ifdef __APPLE__
#include <mach-o/dyld.h>
#endif

extern char **environ;

static const char SERVICE[] = "conchula-service";

/* A growing byte buffer. */
typedef struct {
    char *data;
    size_t len, cap;
} Buffer;

static void reserve(Buffer *b, size_t extra) {
    if (b->len + extra <= b->cap) return;
    size_t cap = b->cap ? b->cap : 4096;
    while (cap < b->len + extra) cap *= 2;
    char *data = realloc(b->data, cap);
    if (!data) {
        perror("conchula");
        exit(1);
    }
    b->data = data;
    b->cap = cap;
}

static void append(Buffer *b, const char *s, size_t n) {
    reserve(b, n);
    memcpy(b->data + b->len, s, n);
    b->len += n;
}

static void append_str(Buffer *b, const char *s) { append(b, s, strlen(s)); }

/* Returns the length of the valid UTF-8 sequence at s (n bytes left), or 0 when it is not one. */
static size_t utf8_length(const unsigned char *s, size_t n) {
    unsigned char c = s[0];
    size_t len;
    unsigned int min;
    if (c < 0x80) return 1;
    if ((c & 0xE0) == 0xC0) len = 2, min = 0x80;
    else if ((c & 0xF0) == 0xE0) len = 3, min = 0x800;
    else if ((c & 0xF8) == 0xF0) len = 4, min = 0x10000;
    else return 0;
    if (len > n) return 0;
    unsigned int cp = c & (0x7F >> len);
    for (size_t i = 1; i < len; i++) {
        if ((s[i] & 0xC0) != 0x80) return 0;
        cp = (cp << 6) | (s[i] & 0x3F);
    }
    if (cp < min || cp > 0x10FFFF || (cp >= 0xD800 && cp <= 0xDFFF)) return 0;
    return len;
}

/* Appends s as a JSON string; bytes that are not UTF-8 become U+FFFD. */
static void append_json(Buffer *b, const char *str) {
    const unsigned char *s = (const unsigned char *)str;
    size_t n = strlen(str);
    append(b, "\"", 1);
    for (size_t i = 0; i < n;) {
        unsigned char c = s[i];
        if (c == '"' || c == '\\') {
            char esc[2] = {'\\', (char)c};
            append(b, esc, 2);
            i++;
        } else if (c < 0x20) {
            char esc[8];
            snprintf(esc, sizeof esc, "\\u%04x", c);
            append_str(b, esc);
            i++;
        } else {
            size_t len = utf8_length(s + i, n - i);
            if (len == 0) {
                append_str(b, "\\ufffd");
                i++;
            } else {
                append(b, (const char *)s + i, len);
                i += len;
            }
        }
    }
    append(b, "\"", 1);
}

/* Runs conchula-service: the one beside this executable, else the first on PATH. */
static void exec_service(char **argv) {
    char path[PATH_MAX];
    ssize_t n = -1;
#ifdef __APPLE__
    uint32_t size = sizeof path;
    char raw[PATH_MAX];
    if (_NSGetExecutablePath(raw, &size) == 0 && realpath(raw, path)) n = (ssize_t)strlen(path);
#else
    n = readlink("/proc/self/exe", path, sizeof path - 1);
#endif
    if (n > 0) {
        path[n] = '\0';
        char *slash = strrchr(path, '/');
        if (slash && (size_t)(slash - path) + sizeof SERVICE + 1 < sizeof path) {
            memcpy(slash + 1, SERVICE, sizeof SERVICE);
            argv[0] = path;
            execv(path, argv);
        }
    }
    argv[0] = (char *)SERVICE;
    execvp(SERVICE, argv);
    fprintf(stderr, "conchula: cannot run %s: %s\n", SERVICE, strerror(errno));
    exit(127);
}

/* Opens /dev/null on any of stdin, stdout and stderr that is closed, so all three can be sent. */
static void fill_stdio(void) {
    for (int fd = 0; fd < 3; fd++) {
        if (fcntl(fd, F_GETFD) == -1 && open("/dev/null", O_RDWR) == -1) {
            perror("conchula");
            exit(1);
        }
    }
}

static int connect_session(const char *path) {
    struct sockaddr_un addr;
    if (strlen(path) >= sizeof addr.sun_path) return -1;
    int fd = socket(AF_UNIX, SOCK_STREAM, 0);
    if (fd < 0) return -1;
    memset(&addr, 0, sizeof addr);
    addr.sun_family = AF_UNIX;
    strcpy(addr.sun_path, path);
    if (connect(fd, (struct sockaddr *)&addr, sizeof addr) < 0) {
        close(fd);
        return -1;
    }
    return fd;
}

/* The variable CONCHULA_<name>, or GUM_<name> when that is not set. */
static const char *env_value(const char *name) {
    static const char *const prefixes[] = {"CONCHULA_", "GUM_"};
    char key[64];
    for (size_t i = 0; i < sizeof prefixes / sizeof *prefixes; i++) {
        snprintf(key, sizeof key, "%s%s", prefixes[i], name);
        const char *value = getenv(key);
        if (value) return value;
    }
    return NULL;
}

static void build_request(Buffer *b, int argc, char **argv) {
    append_str(b, "{\"t\":\"run\",\"argv\":[");
    for (int i = 1; i < argc; i++) {
        if (i > 1) append(b, ",", 1);
        append_json(b, argv[i]);
    }
    append_str(b, "],\"pane\":");
    const char *pane = env_value("PANE");
    if (pane && *pane) append_json(b, pane);
    else append_str(b, "null");
    append_str(b, ",\"cwd\":");
    char cwd[PATH_MAX];
    if (getcwd(cwd, sizeof cwd)) append_json(b, cwd);
    else append_str(b, "null");
    append_str(b, ",\"env\":{");
    int first = 1;
    for (char **e = environ; *e; e++) {
        char *eq = strchr(*e, '=');
        if (!eq || eq == *e) continue;
        if (!first) append(b, ",", 1);
        first = 0;
        *eq = '\0';
        append_json(b, *e);
        *eq = '=';
        append(b, ":", 1);
        append_json(b, eq + 1);
    }
    append_str(b, "}}\n");
}

/* Sends the request with stdin, stdout and stderr attached to its first bytes. */
static int send_request(int sock, const Buffer *b) {
    int fds[3] = {0, 1, 2};
    union {
        char buf[CMSG_SPACE(sizeof fds)];
        struct cmsghdr align;
    } control;
    memset(&control, 0, sizeof control);
    struct iovec iov = {.iov_base = b->data, .iov_len = b->len};
    struct msghdr msg = {0};
    msg.msg_iov = &iov;
    msg.msg_iovlen = 1;
    msg.msg_control = control.buf;
    msg.msg_controllen = sizeof control.buf;
    struct cmsghdr *cmsg = CMSG_FIRSTHDR(&msg);
    cmsg->cmsg_level = SOL_SOCKET;
    cmsg->cmsg_type = SCM_RIGHTS;
    cmsg->cmsg_len = CMSG_LEN(sizeof fds);
    memcpy(CMSG_DATA(cmsg), fds, sizeof fds);
    ssize_t sent;
    do sent = sendmsg(sock, &msg, 0);
    while (sent < 0 && errno == EINTR);
    if (sent < 0) return -1;
    size_t done = (size_t)sent;
    while (done < b->len) {
        ssize_t n = write(sock, b->data + done, b->len - done);
        if (n < 0) {
            if (errno == EINTR) continue;
            return -1;
        }
        done += (size_t)n;
    }
    return 0;
}

/*
 * Returns whether the command is for the pane held by the command that shows the calling program (CONCHULA_HOST_PANE).
 * That pane is only free once the program ends, so waiting for it would never end. The session command always goes to
 * the server.
 */
static int in_host_pane(int argc, char **argv) {
    const char *host = env_value("HOST_PANE");
    if (!host || !*host) return 0;
    if (argc > 1 && strcmp(argv[1], "session") == 0) return 0;
    const char *pane = env_value("PANE");
    return !pane || !*pane || strcmp(pane, host) == 0;
}

int main(int argc, char **argv) {
    const char *session = env_value("SESSION");
    if (!session || !*session || in_host_pane(argc, argv)) exec_service(argv);
    int sock = connect_session(session);
    /* A session that is gone leaves the terminal to conchula-service, which ignores CONCHULA_SESSION. */
    if (sock < 0) exec_service(argv);
    fill_stdio();
    Buffer request = {0};
    build_request(&request, argc, argv);
    if (send_request(sock, &request) < 0) {
        perror("conchula: session");
        return 1;
    }
    free(request.data);
    unsigned char status;
    ssize_t n;
    do n = read(sock, &status, 1);
    while (n < 0 && errno == EINTR);
    if (n != 1) {
        fputs("conchula: session ended\n", stderr);
        return 1;
    }
    return status;
}
