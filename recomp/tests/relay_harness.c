/* relay.c on its own (tests/relay_e2e.py runs it): "host" runs a stand-in game (echoes in upper case) on D2_RELAY_GAME_PORT and calls relay_listen;
 * "join" starts the listener, maps a connect to port 4000, sends lines and checks the answers. */
#include <arpa/inet.h>
#include <ctype.h>
#include <netinet/in.h>
#include <pthread.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/socket.h>
#include <time.h>
#include <unistd.h>
void relay_listen(uint32_t s, uint16_t port); void relay_closed(uint32_t s); void relay_startup(void);
void relay_connect_target(struct sockaddr_in *a); void relay_bind_loopback(struct sockaddr_in *a);
static void *serve(void *arg)
{
    int c = (int)(intptr_t)arg; char b[4096]; ssize_t n;
    while ((n = recv(c, b, sizeof b, 0)) > 0) { for (ssize_t k = 0; k < n; k++) b[k] = (char)toupper((unsigned char)b[k]); send(c, b, (size_t)n, 0); }
    close(c); return 0;
}
int main(int argc, char **argv)
{
    if (!strcmp(argv[1], "host")) {
        int l = socket(AF_INET, SOCK_STREAM, 0), one = 1; setsockopt(l, SOL_SOCKET, SO_REUSEADDR, &one, sizeof one);
        struct sockaddr_in a = {0}; a.sin_family = AF_INET; a.sin_addr.s_addr = htonl(INADDR_ANY); a.sin_port = htons((uint16_t)atoi(getenv("D2_RELAY_GAME_PORT")));
        relay_bind_loopback(&a);
        printf("host: bound to %s\n", inet_ntoa(a.sin_addr)); fflush(stdout);
        if (bind(l, (struct sockaddr *)&a, sizeof a) || listen(l, 8)) { perror("bind"); return 1; }
        relay_listen(0x1001, ntohs(a.sin_port));
        int secs = atoi(argv[2]);
        for (time_t end = time(0) + secs; time(0) < end;) {
            fd_set r; FD_ZERO(&r); FD_SET(l, &r); struct timeval tv = {1, 0};
            if (select(l + 1, &r, 0, 0, &tv) > 0) { int c = accept(l, 0, 0); pthread_t t; pthread_create(&t, 0, serve, (void *)(intptr_t)c); pthread_detach(t); }
        }
        relay_closed(0x1001); printf("host: closed\n"); return 0;
    }
    relay_startup(); sleep(1);
    struct sockaddr_in a = {0}; a.sin_family = AF_INET; a.sin_addr.s_addr = inet_addr("127.0.0.1"); a.sin_port = htons(4000);
    relay_connect_target(&a);
    printf("join: connect to 127.0.0.1:4000 goes to %s:%u\n", inet_ntoa(a.sin_addr), ntohs(a.sin_port)); fflush(stdout);
    int ok = 0;
    for (int round = 0; round < 2; round++) {                 /* two joins in turn: a second game after the first */
        int s = socket(AF_INET, SOCK_STREAM, 0);
        if (connect(s, (struct sockaddr *)&a, sizeof a)) { perror("connect"); return 1; }
        char big[20000]; for (int k = 0; k < (int)sizeof big; k++) big[k] = "abcdefghij"[k % 10];
        send(s, big, sizeof big, 0);
        size_t got = 0; char b[4096]; int bad = 0;
        while (got < sizeof big) { ssize_t n = recv(s, b, sizeof b, 0); if (n <= 0) break; for (ssize_t k = 0; k < n; k++) if (b[k] != "ABCDEFGHIJ"[(got + (size_t)k) % 10]) bad = 1; got += (size_t)n; }
        printf("join: round %d: %zu of %zu bytes back, %s\n", round, got, sizeof big, bad ? "WRONG" : "in order, upper case"); fflush(stdout);
        ok += got == sizeof big && !bad;
        close(s); usleep(300000);
    }
    return ok == 2 ? 0 : 1;
}
