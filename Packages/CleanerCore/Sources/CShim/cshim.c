#include "cshim.h"
#include <errno.h>
#include <string.h>
#include <sys/attr.h>
#include <sys/mount.h>
#include <sys/resource.h>
#include <sys/vnode.h>
#include <unistd.h>

int cshim_disable_materialization(void) {
    return setiopolicy_np(IOPOL_TYPE_VFS_MATERIALIZE_DATALESS_FILES, IOPOL_SCOPE_PROCESS,
                          IOPOL_MATERIALIZE_DATALESS_FILES_OFF);
}

#define TAKE(dst) do { memcpy(&(dst), p, sizeof(dst)); p += sizeof(dst); } while (0)

int cshim_list(int dirfd, void *buffer, size_t size, cshim_callback callback, void *context) {
    struct attrlist want;
    memset(&want, 0, sizeof want);
    want.bitmapcount = ATTR_BIT_MAP_COUNT;
    want.commonattr = ATTR_CMN_RETURNED_ATTRS | ATTR_CMN_NAME | ATTR_CMN_DEVID | ATTR_CMN_OBJTYPE |
                      ATTR_CMN_MODTIME | ATTR_CMN_FLAGS | ATTR_CMN_FILEID | ATTR_CMN_ERROR;
    want.dirattr = ATTR_DIR_MOUNTSTATUS;
    want.fileattr = ATTR_FILE_LINKCOUNT | ATTR_FILE_ALLOCSIZE;

    for (;;) {
        int count = getattrlistbulk(dirfd, &want, buffer, size, 0);
        if (count < 0) { if (errno == EINTR) continue; return errno; }
        if (count == 0) return 0;
        char *record = buffer;
        for (int i = 0; i < count; i++) {
            uint32_t length;
            memcpy(&length, record, sizeof length);
            char *p = record + sizeof length;
            attribute_set_t got;
            cshim_entry e;
            memset(&e, 0, sizeof e);
            e.links = 1;
            TAKE(got);
            // Attributes are packed in this fixed order; ATTR_CMN_ERROR comes first.
            if (got.commonattr & ATTR_CMN_ERROR) { uint32_t v; TAKE(v); e.error = (int32_t)v; }
            if (got.commonattr & ATTR_CMN_NAME) {
                attrreference_t ref; char *base = p; TAKE(ref);
                e.name = base + ref.attr_dataoffset;
            }
            if (got.commonattr & ATTR_CMN_DEVID) { dev_t v; TAKE(v); e.device = v; }
            if (got.commonattr & ATTR_CMN_OBJTYPE) { fsobj_type_t v; TAKE(v); e.type = v; }
            if (got.commonattr & ATTR_CMN_MODTIME) { struct timespec v; TAKE(v); e.modified = v.tv_sec; }
            if (got.commonattr & ATTR_CMN_FLAGS) { uint32_t v; TAKE(v); e.flags = v; }
            if (got.commonattr & ATTR_CMN_FILEID) { uint64_t v; TAKE(v); e.inode = v; }
            if (got.dirattr & ATTR_DIR_MOUNTSTATUS) { uint32_t v; TAKE(v); e.is_mount = v & DIR_MNTSTATUS_MNTPOINT; }
            if (got.fileattr & ATTR_FILE_LINKCOUNT) { uint32_t v; TAKE(v); e.links = v; }
            if (got.fileattr & ATTR_FILE_ALLOCSIZE) { off_t v; TAKE(v); e.allocated = v; }
            if (e.name) callback(&e, context);
            record += length;
        }
    }
}
