// Flags palms on the ProArt P16 touchpad (093A:3014) by their size.
//
// The touchpad measures the size of every contact, but only reports it in vendor fields that Linux ignores, and its own
// palm flag misses many palms or comes late. This clears the "confidence" bit of contacts that are too big for a finger,
// which hid-multitouch turns into MT_TOOL_PALM and libinput then ignores.

#include <linux/bpf.h>
#include <bpf/bpf_helpers.h>
#include <bpf/bpf_tracing.h>

#define REPORT_ID 0x54
#define CONTACTS 5
// id, button/contact count, scan time (2), contacts (5 bytes each), sizes (2 bytes each)
#define CONTACT(i) (4 + 5 * (i))
#define SIZE(i) (4 + 5 * CONTACTS + 2 * (i))
#define REPORT_LEN SIZE(CONTACTS)

#define CONFIDENCE 1
#define TIP 2

#define UNITS_PER_MM 31
#define MAX_X 4645
#define EDGE (20 * UNITS_PER_MM)

// width * height as reported; fingers are up to 7x7 (also in fast swipes), palms 7x8 to 10x11
#define PALM_AREA 56
// for contacts that start at the left or right edge, as long as they stay there
#define EDGE_PALM_AREA 20

// only what is used here, libbpf matches the members with the running kernel by name
struct hid_bpf_ctx {
	__s32 size;
} __attribute__((preserve_access_index));

struct hid_bpf_ops {
	int hid_id;
	int (*hid_device_event)(struct hid_bpf_ctx *ctx, int type, __u64 source);
};

extern __u8 *hid_bpf_get_data(struct hid_bpf_ctx *ctx, unsigned int offset, const __kernel_size_t size) __ksym;

// bit masks of contact ids
static __u32 down, from_edge, edge_palm, palm;

SEC("struct_ops/hid_device_event")
int BPF_PROG(flag_palms, struct hid_bpf_ctx *hctx)
{
	__u8 *data = hid_bpf_get_data(hctx, 0, REPORT_LEN);
	__u32 seen = 0;

	if (!data || data[0] != REPORT_ID)
		return 0;

	for (int i = 0; i < CONTACTS; i++) {
		__u8 *c = data + CONTACT(i);
		__u32 id = 1u << (c[0] >> 4);
		__u32 x = c[1] | c[2] << 8;
		__u32 area = (data[SIZE(i) + 1] >> 4) * (data[SIZE(i) + 1] & 0xf);
		int at_edge = x < EDGE || x > MAX_X - EDGE;

		if (!(c[0] & TIP))
			continue;
		seen |= id;

		if (!(down & id)) {
			palm &= ~id;
			edge_palm &= ~id;
			from_edge = at_edge ? from_edge | id : from_edge & ~id;
		}
		// moved inwards: it's a finger after all, unless it's big
		if (!at_edge)
			from_edge &= ~id;

		if (area >= PALM_AREA)
			palm |= id;
		if (area >= EDGE_PALM_AREA)
			edge_palm |= id;

		if ((palm & id) || (edge_palm & from_edge & id))
			c[0] &= ~CONFIDENCE;
	}
	down = seen;
	return 0;
}

SEC(".struct_ops.link")
struct hid_bpf_ops touchpad_palm = {
	.hid_device_event = (void *)flag_palms,
};

char LICENSE[] SEC("license") = "GPL";
