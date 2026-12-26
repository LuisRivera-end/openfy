#include <pthread.h>
#include <stdlib.h>
#include <limits.h>
#include "Bad.h"

static int shared_counter;
static void *bump(void *unused) {
    for (int i = 0; i < 100000; i++) shared_counter++;
    return unused;
}
void probe_race(void) {
    pthread_t a, b;
    pthread_create(&a, NULL, bump, NULL);
    pthread_create(&b, NULL, bump, NULL);
    pthread_join(a, NULL);
    pthread_join(b, NULL);
}
void probe_heap(void) {
    volatile char *p = malloc(8);
    p[0] = 1;
    free((void *)p);
    p[0] = 2;
}
int probe_ub(int value) {
    volatile int big = INT_MAX;
    return big + value;
}
