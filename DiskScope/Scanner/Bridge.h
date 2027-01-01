#ifndef DSDIRECTORY_H
#define DSDIRECTORY_H
#include <stdint.h>
typedef struct {
    uint64_t ino;
    int64_t size, disk, modified, changed;
    int32_t dev;
    uint32_t flags, links;
    int16_t err;
    uint16_t mode;
} DSInfo; // 56 bytes. One is kept for every scanned item.
typedef int (*DSVisit)(void *,const char *,DSInfo);
int ds_list(const char *,DSInfo,int,void *,DSVisit);
DSInfo ds_info(const char *);
uint64_t ds_clone(const char *);
int ds_read(const char *,DSInfo);
int ds_open_folder(const char *);
int ds_no_hydration(void);
int ds_busy(const char *);
#endif
