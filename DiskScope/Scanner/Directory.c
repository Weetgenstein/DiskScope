#include "Bridge.h"
#include <sys/attr.h>
#include <sys/stat.h>
#include <sys/vnode.h>
#include <fcntl.h>
#include <unistd.h>
#include <dirent.h>
#include <errno.h>
#include <string.h>
#include <libproc.h>
#include <sys/proc_info.h>
static int64_t stamp(struct timespec t) { return (uint64_t)t.tv_sec*1000000000+t.tv_nsec; }
static DSInfo meta(int fd,const char *name) {
    struct stat s;
    if(fstatat(fd,name,&s,AT_SYMLINK_NOFOLLOW))return (DSInfo){.err=errno};
    return (DSInfo){s.st_ino,s.st_size,s.st_blocks*512,stamp(s.st_mtimespec),stamp(s.st_ctimespec),s.st_dev,s.st_flags,s.st_nlink,0,s.st_mode&S_IFMT};
}
// The kernel refuses paths of 1024 bytes or more. Longer ones are walked in parts, still without following links.
// Returns a folder to start from and moves *path to the part below it, or -1 with errno.
#define PART 900
static int start(const char **path){
    int at=AT_FDCWD;
    const char *p=*path;
    while(strlen(p)>PART){
        const char *cut=p+PART;
        while(cut>p&&*cut!='/')cut--;
        if(cut==p){if(at!=AT_FDCWD)close(at);errno=ENAMETOOLONG;return -1;}
        char part[PART+1];
        memcpy(part,p,cut-p);part[cut-p]=0;
        int next=openat(at,part,O_RDONLY|O_DIRECTORY|O_NOFOLLOW_ANY|O_CLOEXEC);
        int e=errno;
        if(at!=AT_FDCWD)close(at);
        if(next<0){errno=e;return -1;}
        at=next;p=cut+1;
    }
    *path=p;return at;
}
static int open_path(const char *path,int flags){
    int at=start(&path);
    if(at==-1)return -1;
    int fd=openat(at,path,flags),e=errno;
    if(at!=AT_FDCWD)close(at);
    errno=e;return fd;
}
DSInfo ds_info(const char *path){
    int at=start(&path);
    if(at==-1)return (DSInfo){.err=errno};
    DSInfo i=meta(at,path);
    if(at!=AT_FDCWD)close(at);
    return i;
}
int ds_open_folder(const char *path){return open_path(path,O_RDONLY|O_DIRECTORY|O_NOFOLLOW_ANY|O_CLOEXEC);}
int ds_read(const char *path,DSInfo i){
    int fd=open_path(path,O_RDONLY|O_NOFOLLOW_ANY|O_NONBLOCK|O_CLOEXEC);
    if(fd<0)return -1;
    struct stat s;
    if(fstat(fd,&s)||!S_ISREG(s.st_mode)||s.st_dev!=i.dev||s.st_ino!=i.ino||stamp(s.st_ctimespec)!=i.changed||(s.st_flags&SF_DATALESS)){close(fd);return -1;}
    return fd;
}
int ds_busy(const char *path) {
    int ids[1024];
    return proc_listpidspath(PROC_ALL_PIDS,0,path,0,ids,sizeof(ids));
}
uint64_t ds_clone(const char *p){
    struct attrlist a={.bitmapcount=ATTR_BIT_MAP_COUNT,.commonattr=ATTR_CMN_RETURNED_ATTRS,.forkattr=ATTR_CMNEXT_CLONEID};
    struct __attribute__((packed, aligned(4))) {uint32_t length;attribute_set_t mask;uint64_t id;} r={0};
    return !getattrlist(p,&a,&r,sizeof r,FSOPT_NOFOLLOW|FSOPT_ATTR_CMN_EXTENDED)&&(r.mask.forkattr&ATTR_CMNEXT_CLONEID)?r.id:0;
}
// The kernel emits four-byte aligned, variable length records. Load scalars via memcpy.
#define TAKE(x) do {if((size_t)(end-p)<sizeof(x))return EIO;memcpy(&(x),p,sizeof(x));p+=sizeof(x);}while(0)
static int bulk(int fd,void *ctx,DSVisit visit){
    struct attrlist attr={.bitmapcount=ATTR_BIT_MAP_COUNT,
        .commonattr=ATTR_CMN_RETURNED_ATTRS|ATTR_CMN_ERROR|ATTR_CMN_NAME|ATTR_CMN_OBJTYPE|ATTR_CMN_DEVID|ATTR_CMN_MODTIME|ATTR_CMN_CHGTIME|ATTR_CMN_FLAGS|ATTR_CMN_FILEID,
        .fileattr=ATTR_FILE_TOTALSIZE|ATTR_FILE_ALLOCSIZE|ATTR_FILE_LINKCOUNT};
    char buf[65536];
    int seen=0;
    for(;;){
        int n=getattrlistbulk(fd,&attr,buf,sizeof buf,0);
        if(n<0)return (seen || errno==EPERM || errno==EACCES) ? errno:ENOTSUP;
        if(!n)return 0;
        seen=1;
        char *row=buf;
        while(n--){
            char *p=row,*end=buf+sizeof buf;
            uint32_t len,type=0;
            attribute_set_t mask;
            TAKE(len);
            if(len<sizeof(len)||len>end-row)return EIO;
            end=row+len;
            TAKE(mask);
            DSInfo i={.links=1};
            uint32_t m=mask.commonattr;
            if(m&ATTR_CMN_ERROR){uint32_t e=0;TAKE(e);i.err=(int16_t)e;}
            if(!(m&ATTR_CMN_NAME))return EIO;
            attrreference_t ref; char *base=p;
            TAKE(ref);
            if(ref.attr_dataoffset<0||ref.attr_dataoffset>=end-base)return EIO;
            char *name=base+ref.attr_dataoffset;
            if(!memchr(name,0,end-name))return EIO;
            if(m&ATTR_CMN_DEVID)TAKE(i.dev);
            if(m&ATTR_CMN_OBJTYPE)TAKE(type);
            struct timespec t;
            if(m&ATTR_CMN_MODTIME){TAKE(t);i.modified=stamp(t);}
            if(m&ATTR_CMN_CHGTIME){TAKE(t);i.changed=stamp(t);}
            if(m&ATTR_CMN_FLAGS)TAKE(i.flags);
            if(m&ATTR_CMN_FILEID)TAKE(i.ino);
            if(mask.fileattr&ATTR_FILE_LINKCOUNT)TAKE(i.links);
            if(mask.fileattr&ATTR_FILE_TOTALSIZE)TAKE(i.size);
            if(mask.fileattr&ATTR_FILE_ALLOCSIZE)TAKE(i.disk);
            i.mode=type==VDIR?S_IFDIR:type==VREG?S_IFREG:0;
            if(i.err!=EACCES && i.err!=EPERM && (!i.mode||!i.ino||!i.dev||i.err||(m|ATTR_CMN_ERROR)!=attr.commonattr||
                (type==VREG&&mask.fileattr!=attr.fileattr)))i=meta(fd,name);
            if(visit(ctx,name,i))return ECANCELED;
            row=end;
        }
    }
}
int ds_list(const char *path,DSInfo i,int method,void *ctx,DSVisit visit){
    int fd=ds_open_folder(path);
    if(fd<0)return errno;
    struct stat s;
    if(fstat(fd,&s)){int e=errno;close(fd);return e;}
    // A listing describes the folder below a mount point. Opening it leads to the other volume.
    if(s.st_dev!=i.dev){close(fd);return EXDEV;}
    if(s.st_ino!=i.ino){close(fd);return ESTALE;}
    if(!method){
        int result=bulk(fd,ctx,visit);
        if(result!=ENOTSUP){close(fd);return result;}
        lseek(fd,0,SEEK_SET);
    }
    DIR *d=fdopendir(fd);
    if(!d){int e=errno;close(fd);return e;}
    int result=0;
    while(1){
        errno=0;struct dirent *entry=readdir(d);
        if(!entry){result=errno;break;}
        const char *n=entry->d_name;
        if(!strcmp(n,".")||!strcmp(n,".."))continue;
        if(visit(ctx,n,meta(fd,n))){result=ECANCELED;break;}
    }
    closedir(d);return result;
}

#include <sys/resource.h>
int ds_no_hydration(void) {
    return setiopolicy_np(IOPOL_TYPE_VFS_MATERIALIZE_DATALESS_FILES,IOPOL_SCOPE_PROCESS,IOPOL_MATERIALIZE_DATALESS_FILES_OFF);
}
