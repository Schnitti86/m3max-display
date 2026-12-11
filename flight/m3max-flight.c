// SPDX-License-Identifier: MIT
/*
 * m3max: Flugschreiber fuer die Initramfs (Test 9).
 *
 * Laeuft als systemd-Unit im Initramfs, noch vor der Passwortabfrage. Haengt die
 * unverschluesselte Boot-Partition ein und schreibt jede Kernelzeile aus
 * /dev/kmsg (von der ersten Zeile des Starts an) nach
 *   <boot>/m3max-flight/flight-NNN.log
 * mit fsync, sobald keine weitere Zeile ansteht.
 *
 * Ab der Zeile ARM (letzte Probe-Stufe vor dem Haenger von Test 7a) schaltet
 * er scharf: drm.debug, appledrm-Debugmeldungen, printk_delay (jede Zeile
 * wartet, bis die vorige auf der Platte ist), Konsole nur noch Warnungen.
 * Kommt DONE nicht, schreibt er per sysrq die Stacks der blockierten Tasks und
 * aller CPUs. Jede Sekunde ein "tick": so zeigt das Log, bis wann Programme
 * noch liefen.
 *
 *   m3max-flight <boot-uuid> [printk_delay_ms]
 */
#define _GNU_SOURCE
#include <errno.h>
#include <fcntl.h>
#include <poll.h>
#include <signal.h>
#include <stdarg.h>
#include <stdio.h>
#include <string.h>
#include <time.h>
#include <unistd.h>
#include <sys/mount.h>
#include <sys/stat.h>
#include <sys/utsname.h>

#define MNT "/run/m3max-flight"
#define ARM "m3max: probe: typec reorder: done"
#define DONE "m3max: probe: probe complete"
#define RUN_SECONDS 300

static int out = -1;
static volatile sig_atomic_t stop;

static void on_term(int sig) { (void)sig; stop = 1; }

static double now(void)
{
	struct timespec ts;

	clock_gettime(CLOCK_MONOTONIC, &ts);
	return ts.tv_sec + ts.tv_nsec / 1e9;
}

static void put(const char *fmt, ...)
{
	char buf[9000];
	va_list ap;
	int n;

	va_start(ap, fmt);
	n = vsnprintf(buf, sizeof(buf), fmt, ap);
	va_end(ap);
	if (n < 0)
		return;
	if (n >= (int)sizeof(buf))
		n = sizeof(buf) - 1;
	if (write(out, buf, n) < 0) {
	}
}

static void note(const char *fmt, ...)
{
	char buf[400];
	va_list ap;

	va_start(ap, fmt);
	vsnprintf(buf, sizeof(buf), fmt, ap);
	va_end(ap);
	put("# [%10.4f] %s\n", now(), buf);
}

static void knob(const char *path, const char *val)
{
	int fd = open(path, O_WRONLY | O_CLOEXEC);
	int ok = 0;

	if (fd >= 0) {
		ok = write(fd, val, strlen(val)) == (ssize_t)strlen(val);
		close(fd);
	}
	note("%s %s = %s", ok ? "gesetzt:" : "NICHT gesetzt:", path, val);
}

static void cat_into(const char *label, const char *path)
{
	char buf[4096];
	int fd = open(path, O_RDONLY | O_CLOEXEC);
	ssize_t n;

	if (fd < 0)
		return;
	n = read(fd, buf, sizeof(buf) - 1);
	close(fd);
	if (n <= 0)
		return;
	buf[n] = 0;
	if (buf[n - 1] == '\n')
		buf[n - 1] = 0;
	put("# %s: %s\n", label, buf);
}

static int mount_boot(const char *uuid)
{
	char dev[128];
	int i;

	snprintf(dev, sizeof(dev), "/dev/disk/by-uuid/%s", uuid);
	mkdir(MNT, 0755);
	/* Self-test (flight.sh): a directory instead of a partition. */
	if (uuid[0] == '/')
		return mount(uuid, MNT, NULL, MS_BIND, NULL);
	/* The disk appears about 0.5 s into the boot; wait up to 30 s. */
	for (i = 0; i < 300 && !stop; i++) {
		if (!mount(dev, MNT, "ext4", MS_NOATIME, NULL))
			return 0;
		usleep(100 * 1000);
	}
	return -1;
}

static int open_log(void)
{
	char path[160];
	int i;

	mkdir(MNT "/m3max-flight", 0755);
	chmod(MNT "/m3max-flight", 0755);
	for (i = 1; i < 1000; i++) {
		snprintf(path, sizeof(path), MNT "/m3max-flight/flight-%03d.log", i);
		out = open(path, O_WRONLY | O_CREAT | O_EXCL | O_APPEND | O_CLOEXEC, 0644);
		if (out >= 0)
			return 0;
		if (errno != EEXIST)
			return -1;
	}
	return -1;
}

/* One /dev/kmsg record: "prio,seq,usec,flags;text\n KEY=value\n..." */
static const char *record(char *buf, ssize_t n)
{
	unsigned long long seq = 0, usec = 0;
	unsigned int prio = 0;
	char *text, *nl;

	buf[n] = 0;
	text = strchr(buf, ';');
	if (!text)
		return NULL;
	sscanf(buf, "%u,%llu,%llu", &prio, &seq, &usec);
	text++;
	nl = strchr(text, '\n');
	if (nl)
		*nl = 0;
	put("[%5llu.%06llu] <%u> %s\n", usec / 1000000, usec % 1000000, prio & 7, text);
	return text;
}

int main(int argc, char **argv)
{
	static char buf[8192];
	const char *delay = argc > 2 ? argv[2] : "25";
	double start = now(), armed = 0, last_tick = 0, last_sync = 0;
	int kmsg, dirty = 0, done = 0, dumps = 0, lines = 0;
	struct utsname un;
	struct pollfd pfd;
	time_t wall;

	if (argc < 2) {
		fprintf(stderr, "Aufruf: m3max-flight <boot-uuid> [printk_delay_ms]\n");
		return 2;
	}
	signal(SIGTERM, on_term);
	signal(SIGINT, on_term);

	/* Open first: the record cursor then starts at the oldest line kept. */
	kmsg = open("/dev/kmsg", O_RDONLY | O_NONBLOCK | O_CLOEXEC);
	if (kmsg < 0)
		return 1;
	if (mount_boot(argv[1]) || open_log()) {
		int k = open("/dev/kmsg", O_WRONLY);

		if (k >= 0) {
			dprintf(k, "<3>m3max: FLUGSCHREIBER LAEUFT NICHT (Boot-Partition %s: %s)\n",
				argv[1], strerror(errno));
			close(k);
		}
		return 1;
	}

	uname(&un);
	wall = time(NULL);
	put("# m3max Flugschreiber (Initramfs), Kernel %s, Uhr %s", un.release, ctime(&wall));
	cat_into("cmdline", "/proc/cmdline");
	note("gestartet %.2f s nach Programmstart; scharf ab '%s' (printk_delay %s ms)",
	     now() - start, ARM, delay);
	fsync(out);
	{
		int k = open("/dev/kmsg", O_WRONLY);

		if (k >= 0) {
			dprintf(k, "<5>m3max: Flugschreiber schreibt auf die Boot-Partition (m3max-flight/)\n");
			close(k);
		}
	}

	pfd.fd = kmsg;
	pfd.events = POLLIN;
	while (!stop && now() - start < RUN_SECONDS) {
		ssize_t n = read(kmsg, buf, sizeof(buf) - 1);
		double t;

		if (n > 0) {
			const char *text = record(buf, n);

			dirty = 1;
			lines++;
			if (text && !armed && strstr(text, ARM)) {
				armed = now();
				fsync(out);
				note("SCHARF");
				/* Console: warnings and worse only, or every debug
				 * line would repaint the screen and log again. */
				knob("/sys/module/printk/parameters/ignore_loglevel", "N");
				knob("/proc/sys/kernel/printk", "4 4 1 7");
				knob("/proc/sys/kernel/sysrq", "1");
				knob("/proc/sys/kernel/hung_task_timeout_secs", "8");
				knob("/proc/dynamic_debug/control", "module appledrm +p");
				knob("/sys/module/drm/parameters/debug", "0x116");
				knob("/proc/sys/kernel/printk_delay", delay);
				fsync(out);
			}
			if (text && !done && strstr(text, DONE)) {
				done = 1;
				note("PROBE FERTIG");
			}
			/* Catching up on the backlog: sync in batches. */
			if (lines % 64)
				continue;
		} else if (n < 0 && errno == EPIPE) {
			note("Zeilen verloren (Kernelpuffer ueberschrieben)");
			continue;
		} else if (n < 0 && errno != EAGAIN && errno != EINTR) {
			note("Lesefehler /dev/kmsg: %s", strerror(errno));
			break;
		}

		t = now();
		if (dirty) {
			fsync(out);
			dirty = 0;
			last_sync = t;
		}
		if (t - last_tick >= 1.0) {
			note("tick (%d Zeilen, letzter fsync %.3f)", lines, last_sync);
			fsync(out);
			last_tick = t;
		}
		/* Probe not finished: is the kernel still alive, and where? */
		if (armed && !done && dumps < 3 && t - armed > 6.0 + dumps * 6.0) {
			dumps++;
			note("Probe nach %.0f s nicht fertig: sysrq-Stacks (%d/3)", t - armed, dumps);
			fsync(out);
			knob("/proc/sys/kernel/printk_delay", "0");
			knob("/proc/sysrq-trigger", "w");
			knob("/proc/sysrq-trigger", "l");
			fsync(out);
		}
		/* Finished: 10 s more with debug output, then back to quiet. */
		if (armed && done == 1 && t - armed > 10.0) {
			done = 2;
			knob("/proc/sys/kernel/printk_delay", "0");
			knob("/sys/module/drm/parameters/debug", "0");
			knob("/proc/dynamic_debug/control", "module appledrm -p");
			fsync(out);
		}
		if (n <= 0)
			poll(&pfd, 1, 200);
	}

	note(stop ? "beendet (Signal, z. B. Wechsel ins entsperrte System)" : "beendet (Zeit abgelaufen)");
	fsync(out);
	close(out);
	if (umount(MNT))
		umount2(MNT, MNT_DETACH);
	return 0;
}
