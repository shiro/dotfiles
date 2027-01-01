// Attaches palm.bpf.o to the HID device given by its sysfs name pattern until it is stopped.
//
// usage: touchpad-palm OBJECT PATTERN    e.g. touchpad-palm palm.bpf.o '0018:093A:3014.*'

#include <bpf/libbpf.h>
#include <glob.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>

int main(int argc, char **argv)
{
	char pattern[256];
	glob_t found;

	if (argc != 3) {
		fprintf(stderr, "usage: %s OBJECT PATTERN\n", argv[0]);
		return 2;
	}
	snprintf(pattern, sizeof(pattern), "/sys/bus/hid/devices/%s", argv[2]);
	if (glob(pattern, 0, NULL, &found)) {
		fprintf(stderr, "no HID device matches %s\n", argv[2]);
		return 1;
	}
	// 0018:093A:3014.0005: the last part is the id in hex
	int hid_id = strtol(strrchr(found.gl_pathv[0], '.') + 1, NULL, 16);

	struct bpf_object *obj = bpf_object__open(argv[1]);
	struct bpf_map *ops = obj ? bpf_object__find_map_by_name(obj, "touchpad_palm") : NULL;
	size_t size;
	int *value = ops ? bpf_map__initial_value(ops, &size) : NULL;
	if (!value) {
		fprintf(stderr, "can't open %s\n", argv[1]);
		return 1;
	}
	*value = hid_id; // the first member of struct hid_bpf_ops

	if (bpf_object__load(obj)) {
		fprintf(stderr, "can't load %s\n", argv[1]);
		return 1;
	}
	if (!bpf_map__attach_struct_ops(ops)) {
		perror("can't attach to the device");
		return 1;
	}
	printf("attached to %s\n", found.gl_pathv[0]);
	fflush(stdout);
	// the kernel detaches it when this process ends
	for (;;)
		pause();
}
