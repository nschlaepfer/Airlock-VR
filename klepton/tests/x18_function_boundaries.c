// Synthetic ELF metadata and instruction/data boundaries, no game payload.
#include "kl_x18.h"
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
typedef struct {uint8_t ident[16];uint16_t type,machine;uint32_t version;uint64_t entry,phoff,shoff;uint32_t flags;uint16_t ehsize,phentsize,phnum,shentsize,shnum,shstrndx;} ehdr;
typedef struct {uint32_t name,type;uint64_t flags,addr,off,size;uint32_t link,info;uint64_t align,entsize;} shdr;
typedef struct {uint32_t name;uint8_t info,other;uint16_t section;uint64_t value,size;} symbol;
static _Alignas(16) unsigned char elf[4096];static unsigned checks;
#define CHECK(x) do{checks++;if(!(x)){fprintf(stderr,"line%d: %s\n",__LINE__,#x);exit(1);}}while(0)
static void put32(size_t at,uint32_t n){memcpy(elf+at,&n,4);}
static shdr section(unsigned i){shdr s;memcpy(&s,elf+0x100+i*sizeof s,sizeof s);return s;}
static void set_section(unsigned i,shdr s){memcpy(elf+0x100+i*sizeof s,&s,sizeof s);}
static void fixture(void){
 memset(elf,0,sizeof elf);ehdr e={.ident={0x7f,'E','L','F',2,1,1},.type=3,.machine=183,.version=1,.shoff=0x100,.ehsize=64,.shentsize=64,.shnum=5,.shstrndx=3};memcpy(elf,&e,sizeof e);
 set_section(1,(shdr){.name=1,.type=1,.flags=6,.addr=0x10000,.off=0x400,.size=256,.align=4});
 set_section(2,(shdr){.name=7,.type=1,.addr=0x30000,.off=0x600,.size=28,.align=4});
 set_section(3,(shdr){.name=21,.type=3,.off=0x800,.size=40,.align=1});
 memcpy(elf+0x800,"\0.text\0.eh_frame_hdr\0.shstrtab\0",31);
 for(unsigned i=0;i<64;i++)put32(0x400+i*4,0xd503201f); // NOP
 put32(0x410,0x01234567);put32(0x414,0x03234567);
 put32(0x420,0xd53bd040); // literal data that happens to spell MRS TPIDR_EL0
 put32(0x424,0x01234567);put32(0x428,0x03234567);
 put32(0x44c,0xd53bd040); // real MRS three instructions after function start
 elf[0x600]=1;elf[0x601]=0x1b;elf[0x602]=3;elf[0x603]=0x3b;
 put32(0x604,4);put32(0x608,1);put32(0x60c,(uint32_t)(int32_t)(0x10040-0x30000));put32(0x610,0x100);
}
static size_t starts(uint64_t **out){size_t n=999;*out=kl_x18_function_starts(elf,sizeof elf,&n);return n;}
static void expect_none(void){uint64_t *p=NULL;CHECK(starts(&p)==0);free(p);}
int main(void){
 fixture();uint64_t *p=NULL;size_t n=starts(&p);CHECK(n==1 && p[0]==0x10040);
 CHECK(kl_x18_is_data(elf+0x400,256,0x4c/4));uint64_t cursor=0x10000,va;size_t bytes;
 CHECK(kl_x18_next_code_bounded(0x10000,256,NULL,0,p,n,&cursor,&va,&bytes));CHECK(va==0x10000 && bytes==64);CHECK(kl_x18_is_data(elf+0x400,bytes,0x20/4));
 CHECK(kl_x18_next_code_bounded(0x10000,256,NULL,0,p,n,&cursor,&va,&bytes));CHECK(va==0x10040 && bytes==192);CHECK(!kl_x18_is_data(elf+0x440,bytes,3));CHECK(!kl_x18_next_code_bounded(0x10000,256,NULL,0,p,n,&cursor,&va,&bytes));
 klx_range skip={0x10020,0x10060};cursor=0x10000;
 CHECK(kl_x18_next_code_bounded(0x10000,256,&skip,1,p,n,&cursor,&va,&bytes));CHECK(va==0x10000 && bytes==32);
 CHECK(kl_x18_next_code_bounded(0x10000,256,&skip,1,p,n,&cursor,&va,&bytes));CHECK(va==0x10060 && bytes==160);free(p);
 fixture();elf[0x600]=2;expect_none();fixture();elf[0x601]=0x9b;expect_none();fixture();elf[0x603]=0xff;expect_none();
 fixture();put32(0x608,UINT32_MAX);expect_none();fixture();shdr s=section(2);s.size=11;set_section(2,s);expect_none();
 fixture();s=section(2);s.off=4090;set_section(2,s);expect_none();
 fixture();put32(0x608,2);put32(0x614,(uint32_t)(int32_t)(0x10000-0x30000));expect_none();
 fixture();put32(0x60c,0);expect_none();fixture();put32(0x60c,(uint32_t)(int32_t)(0x10041-0x30000));expect_none();
 fixture();s=section(2);s.addr=0;set_section(2,s);put32(0x60c,0x80000000);expect_none();
 fixture();s=section(3);s.size=8;set_section(3,s);expect_none();
 // Independent valid function-symbol evidence works without an EH table.
 fixture();s=section(2);s.type=0;set_section(2,s);set_section(4,(shdr){.type=11,.off=0x900,.size=24,.entsize=24});
 symbol sym={.info=2,.section=1,.value=0x10040};memcpy(elf+0x900,&sym,sizeof sym);n=starts(&p);CHECK(n==1 && p[0]==0x10040);free(p);
 sym.info=1;sym.size=32;memcpy(elf+0x900,&sym,sizeof sym);expect_none();klx_range data[8];CHECK(kl_x18_data_ranges(elf,sizeof elf,data,8)==1);CHECK(data[0].start==0x10040 && data[0].end==0x10060);
 // Function-start evidence never re-admits a symbol-classified data range.
 uint64_t boundary=0x10040;cursor=0x10000;CHECK(kl_x18_next_code_bounded(0x10000,256,data,1,&boundary,1,&cursor,&va,&bytes));CHECK(bytes==64);CHECK(kl_x18_next_code_bounded(0x10000,256,data,1,&boundary,1,&cursor,&va,&bytes));CHECK(va==0x10060);
 fixture();for(size_t length=0;length<sizeof elf;length+=7){size_t count=99;uint64_t *v=kl_x18_function_starts(elf,length,&count);for(size_t i=0;i<count;i++)CHECK(v[i]>=0x10000 && v[i]<0x10100 && !(v[i]&3));free(v);checks++;}
 cursor=UINT64_MAX-8;CHECK(!kl_x18_next_code_bounded(UINT64_MAX-8,32,NULL,0,NULL,0,&cursor,&va,&bytes));
 fixture();cursor=0x10000;CHECK(kl_x18_next_code_bounded(0x10000,256,NULL,0,NULL,0,&cursor,&va,&bytes));CHECK(va==0x10000 && bytes==256);
 printf("{\"checks\":%u,\"failures\":0,\"game_payload\":false}\n",checks);return 0;
}
