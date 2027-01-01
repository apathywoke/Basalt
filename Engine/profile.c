// Измеритель для разработки, в выпуски не входит: собирается только с -DBASALT_PROFILE (BASALT_PROFILE=1 scripts/build-app.sh).
// 200 раз в секунду спрашивает у самого занятого потока игры, какую команду Windows он выполняет. Раз в 10 секунд дописывает адреса
// в Basalt/Profile/<номер процесса>.bin, рядом кладёт список модулей и замен ускорителя x87. Разбирает tests/profile.py.
#include <dispatch/dispatch.h>
#include <mach/mach.h>
#include <pthread.h>
#include <signal.h>
#include <stdatomic.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/stat.h>
#include <sys/ucontext.h>
#include <unistd.h>

#define ROOM 400000
static uint64_t *places;
static _Atomic unsigned taken;
static pthread_t target;
static char stem[1200];

static void on_sample(int number, siginfo_t *info, void *context) {
    (void)number, (void)info;
    unsigned at = atomic_fetch_add_explicit(&taken, 1, memory_order_relaxed);
    if (at < ROOM) places[at] = ((ucontext_t *)context)->uc_mcontext->__ss.__rip;
}

static void choose(void *unused) {
    (void)unused;
    static unsigned written;
    thread_act_array_t threads;
    mach_msg_type_number_t count;
    int most = 300;
    if (!task_threads(mach_task_self(), &threads, &count)) {
        for (unsigned i = 0; i < count; i++) {
            thread_basic_info_data_t info;
            mach_msg_type_number_t size = THREAD_BASIC_INFO_COUNT;
            if (!thread_info(threads[i], THREAD_BASIC_INFO, (thread_info_t)&info, &size) && info.cpu_usage > most && pthread_from_mach_thread_np(threads[i])) most = info.cpu_usage, target = pthread_from_mach_thread_np(threads[i]);
            mach_port_deallocate(mach_task_self(), threads[i]);
        }
        vm_deallocate(mach_task_self(), (vm_address_t)threads, count * sizeof(*threads));
    }
    unsigned now = atomic_load(&taken);
    if (now > ROOM) now = ROOM;
    char path[1220];
    snprintf(path, sizeof(path), "%s.bin", stem);
    FILE *file = now > written ? fopen(path, "a") : NULL;
    if (file) fwrite(places + written, 8, now - written, file), fclose(file), written = now;
}

static void knock(void *unused) { (void)unused; if (target) pthread_kill(target, SIGPROF); }

// Открывает файл для списка модулей; NULL, если измерять не просили.
FILE *profile_list(void) {
    const char *games = getenv("BASALT_GAMES"), *slash = games ? strrchr(games, '/') : NULL;
    if (!slash) return NULL;
    char folder[1100], path[1220];
    snprintf(folder, sizeof(folder), "%.*s/Profile", (int)(slash - games), games);
    mkdir(folder, 0755);
    snprintf(stem, sizeof(stem), "%s/%d", folder, getpid());
    snprintf(path, sizeof(path), "%s.txt", stem);
    return fopen(path, "w");
}

void profile_start(void) {
    places = calloc(ROOM, 8);
    struct sigaction action = {.sa_sigaction = on_sample, .sa_flags = SA_SIGINFO | SA_ONSTACK | SA_RESTART};
    if (!places || sigaction(SIGPROF, &action, NULL)) return;
    dispatch_queue_t queue = dispatch_queue_create("basalt.profile", NULL);
    dispatch_source_t often = dispatch_source_create(DISPATCH_SOURCE_TYPE_TIMER, 0, 0, queue), rare = dispatch_source_create(DISPATCH_SOURCE_TYPE_TIMER, 0, 0, queue);
    dispatch_source_set_timer(often, dispatch_time(DISPATCH_TIME_NOW, NSEC_PER_SEC), NSEC_PER_SEC / 200, 0);
    dispatch_source_set_event_handler_f(often, knock);
    dispatch_source_set_timer(rare, dispatch_time(DISPATCH_TIME_NOW, NSEC_PER_SEC), 10 * NSEC_PER_SEC, 0);
    dispatch_source_set_event_handler_f(rare, choose);
    dispatch_resume(often), dispatch_resume(rare);
}
