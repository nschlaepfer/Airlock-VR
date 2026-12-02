// Loads/executes only the owned tiny fixture. No unknown Tier0 callback.
#include "klepton.h"
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/resource.h>
#include <unistd.h>
int main(int argc,char **argv){
 if(argc!=4)return 2;struct rlimit off={0,0};setrlimit(RLIMIT_CORE,&off);alarm(5);
 kl_thread_init();int translated=!strcmp(argv[1],"macho");
 kl_image *p=translated?kl_load_dylib(argv[2]):kl_load(argv[2]);
 if(!p){fprintf(stderr,"load failed:%s\n",kl_error());return 3;}
 unsigned missing=0;kl_missing_imports(p,&missing);if(missing)return 4;
 uintptr_t (*read_base)(void)=kl_sym(p,"tls_boundary_read");
 const uint32_t *literal=kl_sym(p,"literal_tls_word");if(!read_base || !literal)return 5;
 uint32_t instruction;memcpy(&instruction,(const unsigned char*)(void*)read_base+12,4);
 uintptr_t expected;__asm__ volatile("mrs %0,tpidrro_el0":"=r"(expected));
 uintptr_t actual=read_base();int fixed=actual==expected,expected_fixed=atoi(argv[3]);
 const kl_stats *s=kl_get_stats(p);
 printf("{\"mode\":\"%s\",\"correct_thread_base\":%s,\"instruction\":%u,\"literal_unchanged\":%s,\"tls_rewrites\":%u,\"tls_refused_runtime\":%u,\"game_executed\":false}\n",argv[1],fixed?"true":"false",instruction,*literal==0xd53bd040?"true":"false",s->tls_rewrites,s->tls_refused);
 int ok=fixed==expected_fixed && *literal==0xd53bd040 && instruction==(expected_fixed?0xd53bd060u:0xd53bd040u);kl_unload(p);return ok?0:1;
}
