/* SPDX-License-Identifier: MIT */
/*
 * bench_netlink.c - Micro-benchmark for nf_tables table create/delete latency.
 *
 * Strictly suppresses console I/O inside the timed interval, tracks requested
 * vs. completed counts, and exits non-zero on any incomplete run or error.
 */

#define _GNU_SOURCE
#include <errno.h>
#include <limits.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <time.h>
#include <unistd.h>
#include <linux/netlink.h>

#include "../exploit/common/namespace_setup.h"
#include "../exploit/common/netlink_helpers.h"

#define BENCH_TABLE     "bench_tbl"
#define DEFAULT_ROUNDS  500
#define DEFAULT_WARMUP  20

static int parse_nonneg_int(const char *s, int allow_zero, int *out)
{
	char *end = NULL;
	long v;

	if (!s || !*s)
		return -1;
	errno = 0;
	v = strtol(s, &end, 10);
	if (errno != 0 || end == s || *end != '\0')
		return -1;
	if ((allow_zero ? v < 0 : v <= 0) || v > INT_MAX / 2)
		return -1;
	*out = (int)v;
	return 0;
}

static int get_monotonic_ns(uint64_t *out_ns)
{
	struct timespec ts;

	if (clock_gettime(CLOCK_MONOTONIC, &ts) != 0)
		return -1;
	*out_ns = (uint64_t)ts.tv_sec * 1000000000ULL + (uint64_t)ts.tv_nsec;
	return 0;
}

static int create_table(int fd)
{
	struct nlbuf b;
	struct nlmsghdr *nlh;

	nlbuf_init(&b);
	nft_batch_begin(&b);
	nlh = nft_msg_begin(&b, NFT_MSG_NEWTABLE,
			    NLM_F_CREATE | NLM_F_EXCL | NLM_F_ACK, NFPROTO_IPV4);
	nla_put_str(&b, NFTA_TABLE_NAME, BENCH_TABLE);
	nlmsg_end(&b, nlh);
	nft_batch_end(&b);

	return nft_send_quiet(fd, &b);
}

static int delete_table(int fd)
{
	struct nlbuf b;
	struct nlmsghdr *nlh;

	nlbuf_init(&b);
	nft_batch_begin(&b);
	nlh = nft_msg_begin(&b, NFT_MSG_DELTABLE, NLM_F_ACK, NFPROTO_IPV4);
	nla_put_str(&b, NFTA_TABLE_NAME, BENCH_TABLE);
	nlmsg_end(&b, nlh);
	nft_batch_end(&b);

	return nft_send_quiet(fd, &b);
}

static int run_cycles(int fd, int target_cycles, int *completed_cycles,
		      int *completed_ops, const char **fail_op, int *fail_err)
{
	for (int i = 0; i < target_cycles; i++) {
		int rc = create_table(fd);
		if (rc != 0) {
			*fail_op = "NEWTABLE";
			*fail_err = rc;
			return -1;
		}
		(*completed_ops)++;

		rc = delete_table(fd);
		if (rc != 0) {
			*fail_op = "DELTABLE";
			*fail_err = rc;
			return -1;
		}
		(*completed_ops)++;
		(*completed_cycles)++;
	}
	return 0;
}

int main(int argc, char **argv)
{
	int rounds = DEFAULT_ROUNDS;
	int warmup = DEFAULT_WARMUP;
	int fd = -1;
	int warm_cycles = 0, warm_ops = 0;
	int completed_cycles = 0, completed_ops = 0;
	int err_rc = 0;
	const char *err_op = NULL;
	uint64_t t_start = 0, t_end = 0;

	for (int i = 1; i < argc; i++) {
		if (!strcmp(argv[i], "--rounds") && i + 1 < argc) {
			if (parse_nonneg_int(argv[++i], 0, &rounds) != 0) {
				fprintf(stderr, "Invalid --rounds value\n");
				return 2;
			}
		} else if (!strcmp(argv[i], "--warmup") && i + 1 < argc) {
			if (parse_nonneg_int(argv[++i], 1, &warmup) != 0) {
				fprintf(stderr, "Invalid --warmup value\n");
				return 2;
			}
		} else if (i == 1 && argv[i][0] != '-') {
			if (parse_nonneg_int(argv[i], 0, &rounds) != 0) {
				fprintf(stderr, "Invalid rounds argument: %s\n", argv[i]);
				return 2;
			}
		} else {
			fprintf(stderr, "Usage: %s [--rounds N] [--warmup N]\n", argv[0]);
			return 2;
		}
	}

	printf("=== NEXUS Netfilter Table Create/Delete Benchmark ===\n");
	printf("[*] Requested cycles: %d (%d ops), warmup cycles: %d\n",
	       rounds, rounds * 2, warmup);

	if (ns_setup_user_net() < 0) {
		fprintf(stderr, "[-] Failed to configure user/net namespace: %s\n",
			strerror(errno));
		return 1;
	}

	fd = nl_open();
	if (fd < 0) {
		perror("[-] socket(NETLINK_NETFILTER)");
		return 1;
	}

	if (warmup > 0 &&
	    run_cycles(fd, warmup, &warm_cycles, &warm_ops, &err_op, &err_rc) != 0) {
		fprintf(stderr,
			"[-] Warmup %s failed at cycle %d/%d: %d (%s)\n",
			err_op, warm_cycles + 1, warmup, err_rc, strerror(-err_rc));
		printf("NEXUS_BENCH_FAIL netfilter_table_create_delete %d 0 %d 0 warmup_%s %d\n",
		       rounds, rounds * 2, err_op, err_rc);
		close(fd);
		return 1;
	}

	/* Ensure all pre-run output is flushed before starting the timer. */
	fflush(stdout);

	if (get_monotonic_ns(&t_start) != 0) {
		perror("[-] clock_gettime(start)");
		close(fd);
		return 1;
	}

	run_cycles(fd, rounds, &completed_cycles, &completed_ops, &err_op, &err_rc);

	if (get_monotonic_ns(&t_end) != 0) {
		perror("[-] clock_gettime(stop)");
		close(fd);
		return 1;
	}

	close(fd);

	int requested_ops = rounds * 2;
	if (err_op != NULL || completed_cycles != rounds || completed_ops != requested_ops) {
		fprintf(stderr,
			"[-] Incomplete benchmark: %s failed (%d: %s), completed %d/%d cycles (%d/%d ops)\n",
			err_op ? err_op : "unknown", err_rc, strerror(-err_rc),
			completed_cycles, rounds, completed_ops, requested_ops);
		printf("NEXUS_BENCH_FAIL netfilter_table_create_delete %d %d %d %d %s %d\n",
		       rounds, completed_cycles, requested_ops, completed_ops,
		       err_op ? err_op : "unknown", err_rc);
		return 1;
	}

	if (t_end <= t_start) {
		fprintf(stderr, "[-] Non-positive monotonic elapsed time\n");
		printf("NEXUS_BENCH_FAIL netfilter_table_create_delete %d %d %d %d clock 0\n",
		       rounds, completed_cycles, requested_ops, completed_ops);
		return 1;
	}

	double elapsed_sec = (double)(t_end - t_start) * 1e-9;
	double avg_cycle_us = (elapsed_sec / (double)completed_cycles) * 1e6;
	double avg_op_us = (elapsed_sec / (double)completed_ops) * 1e6;
	double ops_sec = (double)completed_ops / elapsed_sec;

	printf("\n--- Results (Table Create/Delete Only) ---\n");
	printf("Requested cycles:              %d (%d ops)\n", rounds, requested_ops);
	printf("Completed cycles:              %d (%d ops)\n", completed_cycles, completed_ops);
	printf("Total elapsed time:            %.6f seconds\n", elapsed_sec);
	printf("Mean cycle latency (new+del):  %.2f us\n", avg_cycle_us);
	printf("Mean op latency (per batch):   %.2f us\n", avg_op_us);
	printf("Throughput:                    %.2f ops/sec\n", ops_sec);
	printf("NEXUS_BENCH_PASS netfilter_table_create_delete %d %d %d %d %.6f %.2f %.2f %.2f\n",
	       rounds, completed_cycles, requested_ops, completed_ops,
	       elapsed_sec, avg_cycle_us, avg_op_us, ops_sec);

	return 0;
}
