#define _GNU_SOURCE
#include "TerminalPTY.h"
#include <errno.h>
#include <fcntl.h>
#include <signal.h>
#include <stdio.h>
#include <string.h>
#include <sys/ioctl.h>
#include <termios.h>
#include <unistd.h>
#ifdef __APPLE__
#include <libproc.h>
#include <util.h>
#else
#include <pty.h>
#endif

int tpty_spawn(const char *path, char *const argv[], char *const envp[], const char *directory,
               unsigned short columns, unsigned short rows, unsigned short width, unsigned short height, pid_t *pid) {
    struct winsize size = { .ws_row = rows, .ws_col = columns, .ws_xpixel = width, .ws_ypixel = height };
    int fd = -1;
    pid_t child = forkpty(&fd, NULL, NULL, &size);
    if (child < 0) return -errno;
    if (child == 0) {
        // Only calls that are safe between fork and exec from here on.
        sigset_t none;
        sigemptyset(&none);
        sigprocmask(SIG_SETMASK, &none, NULL);
        for (int s = 1; s < NSIG; s++) signal(s, SIG_DFL);
        for (int f = 3; f < 1024; f++) close(f);
        struct termios t;
        if (tcgetattr(0, &t) == 0) {
            t.c_iflag |= IUTF8;       // so Backspace removes whole characters, Arabic ones included
            t.c_cc[VERASE] = 0x7F;
            tcsetattr(0, TCSANOW, &t);
        }
        if (directory) (void)!chdir(directory);
        execve(path, argv, envp);
        static const char message[] = "\r\nThis shell can't be started. Check the shell option in Settings.\r\n";
        (void)!write(1, message, sizeof message - 1);
        _exit(127);
    }
    fcntl(fd, F_SETFD, FD_CLOEXEC);
    *pid = child;
    return fd;
}

int tpty_resize(int fd, unsigned short columns, unsigned short rows, unsigned short width, unsigned short height) {
    struct winsize size = { .ws_row = rows, .ws_col = columns, .ws_xpixel = width, .ws_ypixel = height };
    return ioctl(fd, TIOCSWINSZ, &size);
}

pid_t tpty_foreground(int fd) { return tcgetpgrp(fd); }

int tpty_directory(pid_t pid, char *buffer, int size) {
    if (size <= 0) return 0;
#ifdef __APPLE__
    struct proc_vnodepathinfo info;
    if (proc_pidinfo(pid, PROC_PIDVNODEPATHINFO, 0, &info, sizeof info) != (int)sizeof info) return 0;
    strlcpy(buffer, info.pvi_cdir.vip_path, (size_t)size);
    return (int)strlen(buffer);
#else
    char path[64];
    snprintf(path, sizeof path, "/proc/%d/cwd", pid);
    ssize_t n = readlink(path, buffer, (size_t)size - 1);
    if (n < 0) return 0;
    buffer[n] = 0;
    return (int)n;
#endif
}

int tpty_name(pid_t pid, char *buffer, int size) {
    if (size <= 0) return 0;
#ifdef __APPLE__
    int n = proc_name(pid, buffer, (uint32_t)size);
    return n > 0 ? n : 0;
#else
    char path[64];
    snprintf(path, sizeof path, "/proc/%d/comm", pid);
    int f = open(path, O_RDONLY);
    if (f < 0) return 0;
    ssize_t n = read(f, buffer, (size_t)size - 1);
    close(f);
    if (n <= 0) return 0;
    while (n > 0 && buffer[n - 1] == '\n') n--;
    buffer[n] = 0;
    return (int)n;
#endif
}
