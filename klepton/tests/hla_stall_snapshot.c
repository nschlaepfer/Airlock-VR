// Synthetic stacks and private mappings exercise the actual stall-only helper.
// No guest/game is executed; instruction bytes are fixture qualification data.
#include <assert.h>
#include <sys/mman.h>
#include <mach/mach.h>
static unsigned read_calls, read_bytes;
static unsigned mutate_after_read;
static uint64_t *mutate_slot;
static uint64_t mutate_value;
static kern_return_t test_vm_read_overwrite(vm_map_t task, vm_address_t address,
    vm_size_t size, vm_address_t data, vm_size_t *got);
#define vm_read_overwrite test_vm_read_overwrite
#include "../runtime/diag/kl_sample.c"
#undef vm_read_overwrite

struct kl_image { void *base; size_t span; };
static struct kl_image fixture_images[2];
static int images_available = 1;
kl_image *kl_find_image(const char *name) {
    if (!images_available) return NULL;
    if (!strcmp(name,"libtier0.so")) return &fixture_images[0];
    if (!strcmp(name,"librendersystemvulkan.so")) return &fixture_images[1];
    return NULL;
}
void *kl_base(kl_image *image) { return image->base; }
size_t kl_span(kl_image *image) { return image->span; }
const char *kl_addr_image(const void *address,size_t *offset) { (void)address; (void)offset; return NULL; }
const char *kl_il2cpp_method_at(const void *address) { (void)address; return NULL; }
int kl_il2cpp_resolver_init(kl_image *image,const char *path) { (void)image; (void)path; return 0; }
int kl_env_on(const char *name,int fallback) { (void)name; return fallback; }
unsigned kl_env_uint(const char *name,unsigned fallback) { (void)name; return fallback; }

static kern_return_t test_vm_read_overwrite(vm_map_t task,vm_address_t address,
    vm_size_t size,vm_address_t data,vm_size_t *got) {
    read_calls++; read_bytes += (unsigned)size;
    kern_return_t result=vm_read_overwrite(task,address,size,data,got);
    if(mutate_slot && read_calls==mutate_after_read) {*mutate_slot=mutate_value;mutate_slot=NULL;}
    return result;
}
static unsigned checks;
#define CHECK(x) do { checks++; if(!(x)){fprintf(stderr,"failed line %d: %s\n",__LINE__,#x);exit(1);} } while(0)
static uint8_t *allocate(size_t size) {
    void *p=mmap(NULL,size,PROT_READ|PROT_WRITE,MAP_PRIVATE|MAP_ANON,-1,0);
    CHECK(p!=MAP_FAILED);return p;
}
static uintptr_t stack_lo,stack_hi,lock_address;
static uint8_t *stack_bytes,*lock_bytes;
static const void *pcs[32];
static uint64_t fps[32];
static kl_hla_lock_profile profile;
static void put(uintptr_t address,uint64_t value) {memcpy((void *)address,&value,8);}
static void fixture(unsigned kind,unsigned first,unsigned offset) {
    uintptr_t wait=stack_lo+0x100+offset,rw=wait+0x60,render=rw+(kind==1?0x30:0x20);
    pcs[first]=(void *)(profile.base[0]+(kind==1?0x7ab04:0x7ace0));
    pcs[first+1]=(void *)(profile.base[0]+(kind==1?0x7e5f8:0x7e75c));
    pcs[first+2]=(void *)(profile.base[1]+(kind==1?0x2378d0:0x2ae360));
    fps[first]=wait;fps[first+1]=rw;fps[first+2]=render;
    put(wait,rw);put(wait+8,(uintptr_t)pcs[first+1]);put(wait+0x10,lock_address);
    put(rw,render);put(rw+8,(uintptr_t)pcs[first+2]);
    put(rw+0x10,lock_address-0x318);
    if(kind==1)put(rw+0x20,lock_address);
    put(profile.base[1]+0xa510c0,lock_address-0x318);
}
static kl_hla_lock_record collect(unsigned nf,unsigned expected) {
    kl_hla_lock_record records[8];
    unsigned count=kl_hla_lock_collect(&profile,pcs,fps,nf,stack_lo,stack_hi,records,8);
    CHECK(count==expected);
    return count?records[0]:(kl_hla_lock_record){0};
}
int main(void) {
    size_t page=(size_t)getpagesize();
    fixture_images[0]=(struct kl_image){allocate(0x90000),0x90000};
    fixture_images[1]=(struct kl_image){allocate(0xa60000),0xa60000};
    for(unsigned i=0;i<sizeof kl_hla_lock_signatures/sizeof kl_hla_lock_signatures[0];i++) {
        const struct kl_hla_lock_signature *s=&kl_hla_lock_signatures[i];
        memcpy((uint8_t *)fixture_images[s->image].base+s->offset,s->bytes,s->size);
    }
    CHECK(kl_hla_lock_profile_init(&profile));
    for(unsigned i=0;i<sizeof kl_hla_lock_signatures/sizeof kl_hla_lock_signatures[0];i++) {
        const struct kl_hla_lock_signature *s=&kl_hla_lock_signatures[i];
        uint8_t *byte=(uint8_t *)fixture_images[s->image].base+s->offset;
        *byte^=1;CHECK(!kl_hla_lock_profile_init(&profile));*byte^=1;
    }
    images_available=0;CHECK(!kl_hla_lock_profile_init(&profile));images_available=1;
    size_t old_span=fixture_images[1].span;fixture_images[1].span=0x100;
    CHECK(!kl_hla_lock_profile_init(&profile));fixture_images[1].span=old_span;
    CHECK(kl_hla_lock_profile_init(&profile));
    stack_bytes=allocate(page*2);stack_lo=(uintptr_t)stack_bytes;stack_hi=stack_lo+page*2;
    lock_bytes=allocate(page*2);lock_address=(uintptr_t)lock_bytes+0x418;
    put(lock_address,0x200000003ULL);put(lock_address+0x1a0,0x12345678);*(uint32_t *)(lock_address+0x1a8)=1;
    uint8_t original_lock[0x1b0];memcpy(original_lock,(void *)lock_address,sizeof original_lock);
    for(unsigned kind=1;kind<=2;kind++) {
        fixture(kind,0,0);kl_hla_lock_record r=collect(3,1);
        CHECK(r.kind==kind && r.status==1 && r.lock==lock_address && r.fields_stable);
        CHECK(r.fields.words[0]==3 && r.fields.words[1]==2 && r.fields.owner_slot==0x12345678 && r.fields.depth_slot==1);
        CHECK(!memcmp(original_lock,(void *)lock_address,sizeof original_lock));
        const void *saved=pcs[2];pcs[2]=(const char *)saved+4;collect(3,0);pcs[2]=saved;
        saved=pcs[0];pcs[0]=(const char *)saved+4;collect(3,0);pcs[0]=saved;
        uint64_t saved_fp=fps[0];fps[0]=0;CHECK(collect(3,1).status==2);fps[0]=saved_fp;
        fps[0]+=8;CHECK(collect(3,1).status==2);fps[0]=saved_fp;
        uint64_t saved_link=*(uint64_t *)fps[0];put(fps[0],saved_link+16);CHECK(collect(3,1).status==2);put(fps[0],saved_link);
        put(fps[0]+0x10,UINT64_MAX-7);CHECK(collect(3,1).status==3);put(fps[0]+0x10,lock_address);
        if(kind==1) {put(fps[1]+0x20,lock_address+8);CHECK(collect(3,1).status==4);put(fps[1]+0x20,lock_address);}
        else {
            put(profile.base[1]+0xa510c0,lock_address);CHECK(collect(3,1).status==4);put(profile.base[1]+0xa510c0,lock_address-0x318);
            void *global_page=(void *)((profile.base[1]+0xa510c0)&~(page-1));
            CHECK(!mprotect(global_page,page,PROT_READ));CHECK(collect(3,1).status==1);
            CHECK(!mprotect(global_page,page,PROT_READ|PROT_WRITE));
        }
        CHECK(!mprotect(lock_bytes,page*2,PROT_READ));CHECK(collect(3,1).status==3);
        CHECK(!mprotect(lock_bytes,page*2,PROT_READ|PROT_WRITE));
        CHECK(!mprotect(stack_bytes,page*2,PROT_READ));CHECK(collect(3,1).status==2);
        CHECK(!mprotect(stack_bytes,page*2,PROT_READ|PROT_WRITE));
        read_calls=0;mutate_slot=(uint64_t *)(fps[0]+8);mutate_after_read=4;mutate_value=0;
        CHECK(collect(3,1).status==5);fixture(kind,0,0);
    }
    fixture(1,0,0);read_calls=0;mutate_slot=(uint64_t *)lock_address;mutate_after_read=8;mutate_value=0x500000004ULL;
    kl_hla_lock_record changing=collect(3,1);CHECK(changing.status==1 && !changing.fields_stable);
    CHECK(changing.fields.words[0]==4 && changing.fields.words[1]==5);memcpy((void *)lock_address,original_lock,sizeof original_lock);
    // Two separately readable fields cannot legitimize a lock spanning a hole
    // or a non-writable mapping. Check the whole small structure's permissions.
    uintptr_t old_lock=lock_address;lock_address=(uintptr_t)lock_bytes+page-0x100;fixture(1,0,0);
    CHECK(!mprotect(lock_bytes+page,page,PROT_READ));CHECK(collect(3,1).status==3);
    CHECK(!mprotect(lock_bytes+page,page,PROT_READ|PROT_WRITE));lock_address=old_lock;
    for(unsigned i=0;i<9;i++)fixture(i%2+1,i*3,i*0x100);
    kl_hla_lock_record many[16];read_calls=read_bytes=0;
    CHECK(kl_hla_lock_collect(&profile,pcs,fps,27,stack_lo,stack_hi,many,16)==8);
    CHECK(read_bytes<=8*136);unsigned capped_bytes=read_bytes;
    CHECK(kl_hla_lock_collect(&profile,pcs,fps,27,stack_lo,stack_hi,many,3)==3);
    CHECK(kl_hla_lock_collect(&profile,pcs,fps,27,stack_lo,stack_hi,many,0)==0);
    CHECK(kl_hla_lock_collect(&profile,pcs,fps,3,stack_lo,stack_lo,many,8)==0);
    char *printed=NULL;size_t printed_size=0;FILE *stream=open_memstream(&printed,&printed_size);CHECK(stream!=NULL);
    kl_hla_lock_print(stream,0x123,&many[0]);kl_hla_lock_record rejected={.kind=2,.status=3};kl_hla_lock_print(stream,0x123,&rejected);fclose(stream);
    CHECK(strstr(printed,"[stall-lock] schema=1 thread=0x123 kind=1 frame=0 status=1 uncoordinated=1")!=NULL);
    CHECK(strstr(printed,"raw0=0x3 raw4=0x2 owner_slot=0x12345678 depth_slot=1 fields_stable=1")!=NULL);
    char *second=strchr(printed,'\n')+1;CHECK(strstr(second,"status=3 uncoordinated=1\n")!=NULL && strstr(second,"lock=")==NULL);free(printed);
    CHECK(!kl_hla_lock_read(0,original_lock,8,0));CHECK(!kl_hla_lock_read(UINTPTR_MAX-3,original_lock,8,0));
    uintptr_t dead=(uintptr_t)allocate(page);CHECK(!munmap((void *)dead,page));CHECK(!kl_hla_lock_read(dead,original_lock,8,1));
    printf("%u stall-lock checks passed; capped data reads=%u bytes/8 records. Synthetic stacks only; no game freeze fix.\n",checks,capped_bytes);
    munmap(stack_bytes,page*2);munmap(lock_bytes,page*2);munmap(fixture_images[0].base,fixture_images[0].span);munmap(fixture_images[1].base,fixture_images[1].span);
    return 0;
}
