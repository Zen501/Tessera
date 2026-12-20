#ifndef TERMINAL_PTY_H
#define TERMINAL_PTY_H
#include <sys/types.h>

/// Starts a program on a new terminal. Returns the file descriptor to talk to it, or -errno.
int tpty_spawn(const char *path, char *const argv[], char *const envp[], const char *directory,
               unsigned short columns, unsigned short rows, unsigned short width, unsigned short height, pid_t *pid);
int tpty_resize(int fd, unsigned short columns, unsigned short rows, unsigned short width, unsigned short height);
/// The process in front, such as vim, or the shell itself when nothing else is running.
pid_t tpty_foreground(int fd);
/// The folder a process is in, and its name. They return the length, or 0.
int tpty_directory(pid_t pid, char *buffer, int size);
int tpty_name(pid_t pid, char *buffer, int size);
#endif
