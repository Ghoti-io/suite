// SPDX-License-Identifier: LGPL-3.0-only
//
// For net-win.sh: starts an example server on a console of its own, makes one
// request to it, stops it the way asked for, and requires exit status 0.
//
//   net-console.exe STOP REQUEST EXPECT PROGRAM [ARGUMENT...]
//
// STOP is `c` (Ctrl+C) or `eof` (its standard input ends). Ctrl+Break is not
// here: Wine 10 gives it to no handler. Sent to a process group it does
// nothing, and sent to the console it ends programs that handle it.
// REQUEST is sent as it is but for \r, \n and \\; EXPECT has to be in
// what comes back. The port is the last number of the first line the program
// prints that has "listening" in it.
//
// GenerateConsoleCtrlEvent reaches processes that share the caller's console,
// and a program started by a script may have none, so this starts itself again
// with a console (CREATE_NO_WINDOW: one with no window) and works there. A
// window's close, a logoff and a shutdown cannot be produced this way.

#include <winsock2.h>
#include <ws2tcpip.h>
#include <windows.h>

#include <stdio.h>
#include <stdlib.h>
#include <string.h>

#define WAIT_MS 20000

static int fail(const char * what) {
  printf("net-console: %s (error %lu)\n", what, GetLastError());
  return 1;
}

static BOOL WINAPI stay(DWORD kind) {
  (void)kind;
  return TRUE;
}

static int run_again(void) {
  STARTUPINFOA si;
  PROCESS_INFORMATION pi;
  memset(&si, 0, sizeof si);
  si.cb = sizeof si;
  si.dwFlags = STARTF_USESTDHANDLES;
  si.hStdInput = GetStdHandle(STD_INPUT_HANDLE);
  si.hStdOutput = GetStdHandle(STD_OUTPUT_HANDLE);
  si.hStdError = GetStdHandle(STD_ERROR_HANDLE);
  SetEnvironmentVariableA("NET_CONSOLE_INNER", "1");
  if (!CreateProcessA(NULL, GetCommandLineA(), NULL, NULL, TRUE,
          CREATE_NO_WINDOW, NULL, NULL, &si, &pi)) {
    return fail("could not start itself again");
  }
  DWORD code = 1;
  WaitForSingleObject(pi.hProcess, INFINITE);
  GetExitCodeProcess(pi.hProcess, &code);
  return (int)code;
}

static void unescape(char * s) {
  char * to = s;
  for (; *s != '\0'; s++) {
    if (s[0] == '\\' && s[1] != '\0') {
      s++;
      *to++ = *s == 'r' ? '\r' : *s == 'n' ? '\n' : *s;
    } else {
      *to++ = *s;
    }
  }
  *to = '\0';
}

// Kills the program if it is still there when this one ends, however it ends.
static HANDLE job;

int main(int argc, char ** argv) {
  setvbuf(stdout, NULL, _IONBF, 0);
  if (argc < 5) {
    return fail("usage: STOP REQUEST EXPECT PROGRAM [ARGUMENT...]");
  }
  if (getenv("NET_CONSOLE_INNER") == NULL) {
    return run_again();
  }
  const char * stop = argv[1];
  char * request = argv[2];
  const char * expect = argv[3];
  unescape(request);

  JOBOBJECT_EXTENDED_LIMIT_INFORMATION limit;
  memset(&limit, 0, sizeof limit);
  limit.BasicLimitInformation.LimitFlags = JOB_OBJECT_LIMIT_KILL_ON_JOB_CLOSE;
  job = CreateJobObjectA(NULL, NULL);
  SetInformationJobObject(
      job, JobObjectExtendedLimitInformation, &limit, sizeof limit);

  SECURITY_ATTRIBUTES inherit = {sizeof inherit, NULL, TRUE};
  HANDLE in_read, in_write, out_read, out_write;
  if (!CreatePipe(&in_read, &in_write, &inherit, 0) ||
      !CreatePipe(&out_read, &out_write, &inherit, 0)) {
    return fail("no pipe");
  }
  SetHandleInformation(in_write, HANDLE_FLAG_INHERIT, 0);
  SetHandleInformation(out_read, HANDLE_FLAG_INHERIT, 0);
  STARTUPINFOA si;
  PROCESS_INFORMATION pi;
  memset(&si, 0, sizeof si);
  si.cb = sizeof si;
  si.dwFlags = STARTF_USESTDHANDLES;
  si.hStdInput = in_read;
  si.hStdOutput = out_write;
  si.hStdError = GetStdHandle(STD_ERROR_HANDLE);
  char command[4096] = "";
  for (int i = 4; i < argc; i++) {
    if (strlen(command) + strlen(argv[i]) + 4 > sizeof command) {
      return fail("too long a command");
    }
    strcat(command, i > 4 ? " \"" : "\"");
    strcat(command, argv[i]);
    strcat(command, "\"");
  }
  if (!CreateProcessA(NULL, command, NULL, NULL, TRUE,
          0, NULL, NULL, &si, &pi)) {
    return fail("the program did not start");
  }
  AssignProcessToJobObject(job, pi.hProcess);
  CloseHandle(in_read);
  CloseHandle(out_write);

  char said[4096];
  size_t len = 0;
  char * line = NULL;
  while (line == NULL && len < sizeof said - 1) {
    DWORD n = 0;
    if (!ReadFile(out_read, said + len, 1, &n, NULL) || n == 0) {
      return fail("the program ended before it listened");
    }
    len += n;
    said[len] = '\0';
    if (said[len - 1] == '\n') {
      line = strstr(said, "listening");
    }
  }
  char * colon = line == NULL ? NULL : strrchr(line, ':');
  const int port = colon == NULL ? 0 : atoi(colon + 1);
  if (port <= 0) {
    return fail("no port in what it says");
  }

  WSADATA wsa;
  WSAStartup(MAKEWORD(2, 2), &wsa);
  SOCKET s = socket(AF_INET, SOCK_STREAM, 0);
  struct sockaddr_in at;
  memset(&at, 0, sizeof at);
  at.sin_family = AF_INET;
  at.sin_port = htons((u_short)port);
  at.sin_addr.s_addr = htonl(INADDR_LOOPBACK);
  DWORD wait = WAIT_MS;
  setsockopt(s, SOL_SOCKET, SO_RCVTIMEO, (const char *)&wait, sizeof wait);
  if (connect(s, (struct sockaddr *)&at, sizeof at) != 0 ||
      send(s, request, (int)strlen(request), 0) != (int)strlen(request)) {
    return fail("no connection");
  }
  char got[65536];
  int have = 0;
  got[0] = '\0';
  while (strstr(got, expect) == NULL) {
    const int n = recv(s, got + have, (int)sizeof got - 1 - have, 0);
    if (n <= 0) {
      printf("%s\n", got);
      return fail("the answer is not the one expected");
    }
    have += n;
    got[have] = '\0';
  }
  closesocket(s);

  if (strcmp(stop, "eof") == 0) {
    CloseHandle(in_write);
  } else {
    // The console is this process's and the program's only, so the event may go
    // to all of it; this one is not to end by it.
    SetConsoleCtrlHandler(stay, TRUE);
    if (!GenerateConsoleCtrlEvent(CTRL_C_EVENT, 0)) {
      return fail("the console event was refused");
    }
  }
  const DWORD start = GetTickCount();
  if (WaitForSingleObject(pi.hProcess, WAIT_MS) != WAIT_OBJECT_0) {
    return fail("told to stop, it did not");
  }
  DWORD code = 1;
  GetExitCodeProcess(pi.hProcess, &code);
  printf("answered, and stopped by %s after %lu ms with status %lu\n", stop,
      GetTickCount() - start, code);
  return code == 0 ? 0 : 1;
}
