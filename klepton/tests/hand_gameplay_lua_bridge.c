#include <lua.h>
#include <lauxlib.h>
#include <math.h>
#include <time.h>
#include <assert.h>
#include <stdio.h>
#include "../runtime/xr/kl_hand_gameplay.h"
#ifndef KLHG_EXACT_CALLBACK
#error Exact production kl_lua_hand_gameplay callback must be extracted and provided.
#endif
#include KLHG_EXACT_CALLBACK
static int invoke(lua_State *L,uint64_t source,double event) {
    lua_pushnumber(L,(lua_Number)source);lua_pushcclosure(L,kl_lua_hand_gameplay,1);lua_pushnumber(L,event);
    assert(lua_pcall(L,1,1,0)==0);int accepted=lua_toboolean(L,-1);lua_pop(L,1);return accepted;
}
static double now(void){struct timespec t;assert(!clock_gettime(CLOCK_UPTIME_RAW,&t));return (double)t.tv_sec+(double)t.tv_nsec*1e-9;}
int main(void) {
    lua_State *L=luaL_newstate();assert(L);uint64_t source=kl_hand_gameplay_new_source();unsigned checks=0;
    for(int code=0;code<=7;code++){assert(invoke(L,source,code));checks++;}
    kl_hand_gameplay_context c;assert(kl_hand_gameplay_context_read(now(),&c));checks++;
    assert(c.present_events==(KLHG_CONTEXT_GRAB_STARTED|KLHG_CONTEXT_GRAB_ENDED) && c.grab_state==KLHG_GRAB_ENDED);checks++;
    kl_hand_gameplay_frame f;assert(kl_hand_gameplay_read(now(),&f) && !f.event);checks++;
    const double bad[]={-1,8,99,0.5,NAN,INFINITY,-INFINITY};
    for(unsigned i=0;i<sizeof bad/sizeof *bad;i++){assert(!invoke(L,source,bad[i]));checks++;}
    assert(kl_hand_gameplay_context_read(now(),&c) && c.grab_state==KLHG_GRAB_ENDED);checks++;
    lua_close(L);printf("%u exact production Lua C-bridge validation checks; no game/VM injection.\n",checks);return 0;
}
