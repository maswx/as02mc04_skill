// Linux x86 userspace BAR access: no XDMA kernel driver is required.
#define _POSIX_C_SOURCE 200809L
#include <errno.h>
#include <fcntl.h>
#include <inttypes.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/mman.h>
#include <sys/stat.h>
#include <unistd.h>

#define MAP_SIZE 0x2000u
static volatile uint32_t *bar;
static int indirect;
static void die(const char *msg) { perror(msg); exit(1); }
static uint32_t number(const char *s) {
    char *end; errno=0; unsigned long value=strtoul(s,&end,0);
    if(errno || !*s || *end || value>UINT32_MAX) {
        fprintf(stderr,"Invalid 32-bit number: %s\n",s); exit(2);
    }
    return (uint32_t)value;
}
static int sys_read(const char *device,const char *leaf,char *data,size_t length) {
    char path[512]; snprintf(path,sizeof(path),"%s/%s",device,leaf);
    int fd=open(path,O_RDONLY); if(fd<0) return -1;
    ssize_t n=read(fd,data,length-1); close(fd);
    if(n<0) return -1;
    data[n]=0; return 0;
}
static uint32_t rd(uint32_t off) { return bar[off/4]; }
static void wr(uint32_t off,uint32_t value) {
    bar[off/4]=value;
    (void)rd(0); // Flush the PCIe posted write before returning.
}
static int check(uint32_t offset,uint32_t expected) {
    uint32_t got=rd(offset);
    if(got==expected) return 0;
    fprintf(stderr,"FAIL offset 0x%04x expected 0x%08x got 0x%08x\n",offset,expected,got);
    return 1;
}
static uint32_t ram_rd(unsigned index) {
    if(indirect) {wr(0x18,index);return rd(0x1c);}
    return rd(0x1000+4*index);
}
static void ram_wr(unsigned index,uint32_t data) {
    if(indirect) {wr(0x18,index);wr(0x1c,data);}
    else wr(0x1000+4*index,data);
}
static int selftest(void) {
    uint32_t saved_scratch=rd(8), saved_led=rd(12), saved_ram[1024];
    uint32_t saved_index=rd(0x18);
    uint32_t first=rd(0x10); int errors=0;
    for(unsigned i=0;i<1024;i++) saved_ram[i]=ram_rd(i);
    const uint32_t patterns[]={0,UINT32_MAX,0x55555555,0xaaaaaaaa,0x12345678};
    for(unsigned p=0;p<sizeof(patterns)/sizeof(patterns[0]);p++) {
        wr(8,patterns[p]); errors+=check(8,patterns[p]);
        for(unsigned i=0;i<1024;i++) ram_wr(i,patterns[p]^i);
        for(unsigned i=0;i<1024;i++) {
            uint32_t got=ram_rd(i);
            if(got!=(patterns[p]^i)) {
                if(errors<16) fprintf(stderr,"FAIL RAM[%u] expected %08x got %08x\n",i,patterns[p]^i,got);
                errors++;
            }
        }
    }
    for(unsigned i=0;i<7;i++) { wr(12,1u<<i); errors+=check(12,1u<<i); }
    errors+=check(4,0x10000); errors+=check(0x14,1);
    if(rd(0x10)==first) { fprintf(stderr,"FAIL: cycle counter did not advance\n"); errors++; }
    for(unsigned i=0;i<1024;i++) ram_wr(i,saved_ram[i]);
    wr(0x18,saved_index);
    wr(8,saved_scratch); wr(12,saved_led);
    printf("%s: scratch patterns, 5120 RAM comparisons, LED readback, version, link, counter\n",errors?"FAIL":"PASS");
    return errors?1:0;
}
int main(int argc,char **argv) {
    if(argc<3) {
        fprintf(stderr,"Usage: %s BDF info|probe|selftest|legacy-selftest|read OFFSET|write OFFSET VALUE\n",argv[0]);
        return 2;
    }
#if !defined(__x86_64__) && !defined(__i386__)
    fprintf(stderr,"This example's MMIO ordering is validated only on x86 Linux\n"); return 2;
#endif
    unsigned domain,bus,slot,func; int used=0;
    if(sscanf(argv[1],"%x:%x:%x.%x%n",&domain,&bus,&slot,&func,&used)!=4 || argv[1][used]) {
        domain=0; used=0;
        if(sscanf(argv[1],"%x:%x.%x%n",&bus,&slot,&func,&used)!=3 || argv[1][used]) {
            fprintf(stderr,"Invalid PCI BDF\n"); return 2;
        }
    }
    if(domain>65535 || bus>255 || slot>31 || func>7) return 2;
    char device[256],path[512],value[64];
    snprintf(device,sizeof(device),"/sys/bus/pci/devices/%04x:%02x:%02x.%x",domain,bus,slot,func);
    const char *op=argv[2];
    int probe=!strcmp(op,"probe");
    indirect=!strcmp(op,"legacy-selftest");
    unsigned vendor=0,id=0;
    if(sys_read(device,"vendor",value,sizeof(value)) || sscanf(value,"%x",&vendor)!=1 ||
       sys_read(device,"device",value,sizeof(value)) || sscanf(value,"%x",&id)!=1) {
        fprintf(stderr,"Cannot read endpoint identity\n"); return 2;
    }
    if(!((vendor==0x10ee && id==0xa004) || ((probe || indirect) && vendor==0xdabc && id==0x1017))) {
        fprintf(stderr,"Refusing: expected device 10ee:a004 (program the reference bitstream first)\n"); return 2;
    }
    snprintf(path,sizeof(path),"%s/driver",device);
    struct stat st;
    if(lstat(path,&st)==0) { fprintf(stderr,"Refusing BAR access while a kernel driver is bound\n"); return 2; }
    if(errno!=ENOENT) die("driver identity check");
    int writing=!strcmp(op,"write") || !strcmp(op,"selftest") || indirect;
    if((!strcmp(op,"info") || probe || !strcmp(op,"selftest") || indirect) ? argc!=3 :
       !strcmp(op,"read") ? argc!=4 : !strcmp(op,"write") ? argc!=5 : 1) {
        fprintf(stderr,"Invalid operation or argument count\n"); return 2;
    }
    uint32_t off=argc>=4?number(argv[3]):0;
    if((off&3) || !((off<=0x1c) || (off>=0x1000 && off<0x2000))) {
        fprintf(stderr,"Offset must name an aligned implemented register or RAM word\n"); return 2;
    }
    if(!strcmp(op,"write") && off!=8 && off!=12 && off!=0x18 && off!=0x1c && off<0x1000) {
        fprintf(stderr,"Read-only register\n"); return 2;
    }
    snprintf(path,sizeof(path),"%s/resource0",device);
    int fd=open(path,writing?O_RDWR|O_SYNC:O_RDONLY|O_SYNC); if(fd<0) die("open resource0");
    if(fstat(fd,&st)<0) die("fstat resource0");
    size_t map_size=probe?0x18:indirect?0x20:MAP_SIZE;
    if(st.st_size<(off_t)map_size) {fprintf(stderr,"BAR0 is smaller than the reference map\n");close(fd);return 2;}
    bar=mmap(NULL,map_size,writing?PROT_READ|PROT_WRITE:PROT_READ,MAP_SHARED,fd,0);
    if(bar==MAP_FAILED) die("mmap resource0");
    int result=0;
    if(check(0,0x41303450)) { result=1; goto finish; }
    if(!strcmp(op,"selftest") || indirect) result=selftest();
    else if(!strcmp(op,"info") || probe)
        printf("ID=%08x VERSION=%08x SCRATCH=%08x LED=%02x CYCLES=%u LINK=%u\n",rd(0),rd(4),rd(8),rd(12),rd(0x10),rd(0x14));
    else if(!strcmp(op,"read")) printf("0x%08x\n",rd(off));
    else { wr(off,number(argv[4])); printf("0x%08x\n",rd(off)); }
finish:
    munmap((void*)bar,map_size);close(fd);return result;
}
