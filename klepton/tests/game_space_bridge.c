/* Test the actual Lua boundary and shipped lifecycle scripts with a simulated
 * engine scheduler. This does not substitute for a real game or headset run. */
#define KL_OPENVR_SHIM 1
#include "../runtime/linux/kl_lua.c"
static double test_now=1;
double klvr_plat_now(void) {return test_now;}
static int test_clock(lua_State *L) {test_now=lua_tonumber(L,1);return 0;}
static int test_read(lua_State *L) {
    kl_game_space_frame f;int ok=kl_game_space_read(test_now,&f);
    lua_pushboolean(L,ok);lua_pushnumber(L,(lua_Number)f.epoch);
    lua_pushnumber(L,(lua_Number)f.revision);lua_pushnumber(L,(lua_Number)f.sequence);
    lua_pushnumber(L,f.world_from_anchor[3]);lua_pushnumber(L,f.literal_for_hand[0]);return 6;
}
static int test_rebind(lua_State *L) {
    lua_pushnumber(L,(lua_Number)kl_game_space_new_source());
    lua_pushcclosure(L,kl_lua_game_space,1);lua_setglobal(L,"KLGameSpace");return 0;
}
int main(int argc,char **argv) {
    if(argc!=4)return 2;
    lua_State *L=luaL_newstate();if(!L)return 2;luaL_openlibs(L);
    lua_pushcclosure(L,test_clock,0);lua_setglobal(L,"TestClock");
    lua_pushcclosure(L,test_read,0);lua_setglobal(L,"TestRead");
    lua_pushcclosure(L,test_rebind,0);lua_setglobal(L,"TestRebind");test_rebind(L);
    lua_newtable(L);for(int i=1;i<=2;i++){lua_pushstring(L,argv[i]);lua_rawseti(L,-2,i);}lua_setglobal(L,"arg");
    int result=luaL_loadfile(L,argv[3]);if(!result)result=lua_pcall(L,0,0,0);
    if(result)fprintf(stderr,"%s\n",lua_tostring(L,-1));lua_close(L);return result?1:0;
}
