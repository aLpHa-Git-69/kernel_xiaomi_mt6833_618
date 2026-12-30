#ifndef _KERNEL_SCHED_BORE_H
#define _KERNEL_SCHED_BORE_H

#include <linux/sched.h>
#include <linux/sched/cputime.h>
#include <linux/atomic.h>
#include <linux/list.h>
#include <linux/rcupdate.h>
#include <linux/build_bug.h>

#define BORE_BC_TIMESTAMP_SHIFT 16

struct bore_bc {
	union {
		struct {
			u64		timestamp:	48;
			u64		penalty:	16;
		};
		u64			value;
	};
};

struct bore_ctx {
	u64				burst_time;
	u16				prev_penalty;
	u16				curr_penalty;
	union {
		u16			penalty;
		struct {
			u8		_;
			u8		score;
		};
	};
	bool			stop_update;
	bool			futex_waiting;
	struct bore_bc	subtree;
	struct bore_bc	group;
};

static inline struct bore_ctx *task_bore(struct task_struct *p)
{
	BUILD_BUG_ON(sizeof(struct bore_ctx) > sizeof(p->android_oem_data1));
	return (struct bore_ctx *)p->android_oem_data1;
}

#define SCHED_BORE_AUTHOR   "Masahito Suzuki"
#define SCHED_BORE_PROGNAME "BORE CPU Scheduler modification"

#define SCHED_BORE_VERSION  "6.6.1"

extern u8   __read_mostly sched_bore;
extern u8   __read_mostly sched_burst_inherit_type;
extern u8   __read_mostly sched_burst_smoothness;
extern u8   __read_mostly sched_burst_penalty_offset;
extern uint __read_mostly sched_burst_penalty_scale;
extern uint __read_mostly sched_burst_cache_lifetime;

extern u8   effective_prio_bore(struct task_struct *p);
extern void update_curr_bore(struct task_struct *p, u64 delta_exec);
extern void restart_burst_bore(struct task_struct *p);
extern void restart_burst_rescale_deadline_bore(struct task_struct *p);
extern void task_fork_bore(struct task_struct *p, struct task_struct *parent,
													u64 clone_flags, u64 now);
extern void sched_init_bore(void);
extern void reset_task_bore(struct task_struct *p);

extern int  sched_bore_update_handler(const struct ctl_table *table,
	int write, void __user *buffer, size_t *lenp, loff_t *ppos);
extern int  sched_burst_inherit_type_update_handler(const struct ctl_table *table,
	int write, void __user *buffer, size_t *lenp, loff_t *ppos);

extern void reweight_entity(
	struct cfs_rq *cfs_rq, struct sched_entity *se, unsigned long weight);

#endif /* _KERNEL_SCHED_BORE_H */
