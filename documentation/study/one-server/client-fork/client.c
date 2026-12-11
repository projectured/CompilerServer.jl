// A client that asks a holder for a fork that belongs to this process.
//
//     client SOCKET [ARGUMENT...]
//
// The client connects to the socket of the holder (`holder.jl`). It sends its three standard
// files, and what the fork needs to belong to this process: the control group of this process,
// its set of cores, its score for the out-of-memory killer, its folder, its arguments and its
// environment. Then it waits. The holder answers the exit code of the fork, or 128 plus the
// number of the signal that ended the fork, and the client exits with that code.
//
// The exit code 125 says that the client did not reach a holder, and 124 that the holder went
// away with no answer.

#define _GNU_SOURCE
#include <sched.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/socket.h>
#include <sys/un.h>
#include <unistd.h>

extern char **environ;

static char *payload;
static size_t payload_size;
static size_t payload_room;

// Add one field to the payload. A field ends with a zero byte.
static void add_field(const char *text)
{
    size_t length = strlen(text) + 1;
    if (payload_size + length > payload_room) {
        payload_room = 2 * (payload_size + length);
        payload = realloc(payload, payload_room);
        if (payload == NULL)
            exit(125);
    }
    memcpy(payload + payload_size, text, length);
    payload_size += length;
}

// The first line of a file of /proc, with no line end.
static void read_line(const char *path, char *line, size_t room)
{
    line[0] = 0;
    FILE *file = fopen(path, "r");
    if (file == NULL)
        return;
    if (fgets(line, (int)room, file) == NULL)
        line[0] = 0;
    fclose(file);
    line[strcspn(line, "\n")] = 0;
}

static int write_fully(int fd, const char *bytes, size_t count)
{
    while (count > 0) {
        ssize_t done = write(fd, bytes, count);
        if (done <= 0)
            return 0;
        bytes += done;
        count -= (size_t)done;
    }
    return 1;
}

int main(int argc, char **argv)
{
    if (argc < 2) {
        fprintf(stderr, "usage: client SOCKET [ARGUMENT...]\n");
        return 125;
    }
    int holder = socket(AF_UNIX, SOCK_STREAM | SOCK_CLOEXEC, 0);
    struct sockaddr_un address = {.sun_family = AF_UNIX};
    strncpy(address.sun_path, argv[1], sizeof(address.sun_path) - 1);
    if (holder < 0 || connect(holder, (struct sockaddr *)&address, sizeof(address)) != 0) {
        perror("client: no holder at the socket");
        return 125;
    }

    char line[4096];
    // The control group: the line `0::PATH` of the unified hierarchy.
    read_line("/proc/self/cgroup", line, sizeof(line));
    add_field(strncmp(line, "0::", 3) == 0 ? line + 3 : "");
    // The set of cores, as the hexadecimal digits of its bytes.
    cpu_set_t cores;
    CPU_ZERO(&cores);
    sched_getaffinity(0, sizeof(cores), &cores);
    char digits[2 * sizeof(cores) + 1];
    for (size_t i = 0; i < sizeof(cores); i++)
        snprintf(digits + 2 * i, 3, "%02x", ((unsigned char *)&cores)[i]);
    add_field(digits);
    read_line("/proc/self/oom_score_adj", line, sizeof(line));
    add_field(line);
    add_field(getcwd(line, sizeof(line)) != NULL ? line : "/");
    snprintf(line, sizeof(line), "%d", argc - 2);
    add_field(line);
    for (int i = 2; i < argc; i++)
        add_field(argv[i]);
    for (char **entry = environ; *entry != NULL; entry++)
        add_field(*entry);

    // The first message has the size of the payload, and it carries the three standard files.
    uint32_t size = (uint32_t)payload_size;
    struct iovec part = {.iov_base = &size, .iov_len = sizeof(size)};
    union {
        char bytes[CMSG_SPACE(3 * sizeof(int))];
        struct cmsghdr align;
    } control;
    memset(&control, 0, sizeof(control));
    struct msghdr message = {.msg_iov = &part, .msg_iovlen = 1, .msg_control = control.bytes,
                             .msg_controllen = sizeof(control.bytes)};
    struct cmsghdr *files = CMSG_FIRSTHDR(&message);
    files->cmsg_level = SOL_SOCKET;
    files->cmsg_type = SCM_RIGHTS;
    files->cmsg_len = CMSG_LEN(3 * sizeof(int));
    int standard[3] = {0, 1, 2};
    memcpy(CMSG_DATA(files), standard, sizeof(standard));
    if (sendmsg(holder, &message, 0) != (ssize_t)sizeof(size) || !write_fully(holder, payload, payload_size)) {
        perror("client: the holder took no request");
        return 125;
    }

    int32_t code = 0;
    size_t got = 0;
    while (got < sizeof(code)) {
        ssize_t done = read(holder, (char *)&code + got, sizeof(code) - got);
        if (done <= 0)
            return 124;
        got += (size_t)done;
    }
    return code;
}
