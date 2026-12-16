#ifndef CSHIM_H
#define CSHIM_H
#include <stdint.h>
#include <sys/types.h>

typedef struct {
    const char *name;
    uint32_t type;        // VREG, VDIR, VLNK...
    uint32_t flags;       // st_flags
    uint32_t links;
    uint64_t inode;
    int64_t allocated;    // bytes on disk
    int64_t modified;     // seconds since 1970
    int32_t device;
    uint32_t is_mount;
    int32_t error;
} cshim_entry;

typedef void (*cshim_callback)(const cshim_entry *entry, void *context);

/// Lists one directory with getattrlistbulk. Returns 0, or an errno value.
int cshim_list(int dirfd, void *buffer, size_t size, cshim_callback callback, void *context);

/// Stops this process from downloading cloud-only files just by looking at them.
int cshim_disable_materialization(void);

enum { CSHIM_REG = 1, CSHIM_DIR = 2, CSHIM_LNK = 5 };
#define CSHIM_DATALESS 0x40000000u
#endif
