# Host build of the OpenVR shim and its tests (Linux or macOS).
# On Vision Pro the same sources are compiled into Klepton's runtime with
# platform/klvr_platform_klepton.c instead of the null platform; see README.md.
#
#   make test        build and run the tests
#   make regen       regenerate src/generated/ (needs OPENVR_REPO and STEAMVR_UNITY_REPO)
#
# VULKAN_INCLUDE must point at Khronos Vulkan-Headers/include.

CXX      ?= c++
CC       ?= cc
VULKAN_INCLUDE ?= /usr/include
CXXFLAGS ?= -O2 -g
CXXFLAGS += -std=c++17 -fPIC -fvisibility=hidden -Wall -Wextra -Wno-unused-parameter -Werror=missing-declarations \
            -DVR_API_EXPORT -Isrc -idirafter third_party/openvr -I$(VULKAN_INCLUDE)
CFLAGS   ?= -O2 -g
CFLAGS   += -std=gnu11 -fPIC -Wall -Wextra

SRC  = src/klvr_core.cpp src/klvr_private.cpp src/klvr_overlay.cpp src/klvr_registry.cpp src/klvr_system.cpp src/klvr_compositor.cpp \
       src/klvr_vk_submit.cpp src/klvr_input.cpp src/klvr_fire_trace.cpp src/klvr_fire_identity.cpp src/klvr_fire_build.cpp src/klvr_skeleton.cpp src/klvr_json.cpp src/klvr_misc.cpp src/klvr_trace.cpp \
       src/klvr_keyboard.cpp
OBJ  = $(SRC:src/%.cpp=build/%.o)

# Keep the SDK's plain-text `version` file behind the C++ standard headers.
# Use the native library name and loader-relative path on macOS.
ifeq ($(shell uname -s),Darwin)
SHIM_LIB = build/libklvr_openvr_null.dylib
# The null test platform has no optional guest-stack diagnostic provider.
SHARED_FLAGS = -dynamiclib -Wl,-install_name,@rpath/libklvr_openvr_null.dylib -Wl,-U,_kl_fault_print_frames
TEST_RPATH = @executable_path
else
SHIM_LIB = build/libklvr_openvr_null.so
SHARED_FLAGS = -shared
TEST_RPATH = $$ORIGIN
endif

all: $(SHIM_LIB) build/test_shim

build/%.o: src/%.cpp src/*.h src/generated/*
	@mkdir -p build
	$(CXX) $(CXXFLAGS) -c $< -o $@

build/klvr_platform_null.o: platform/klvr_platform_null.c platform/klvr_platform_null.h src/klvr_platform.h
	@mkdir -p build
	$(CC) $(CFLAGS) -c $< -o $@

$(SHIM_LIB): $(OBJ) build/klvr_platform_null.o
	$(CXX) $(SHARED_FLAGS) -o $@ $^ -lpthread

build/test_shim: tests/test_shim.cpp $(SHIM_LIB)
	$(CXX) $(CXXFLAGS) -Iplatform -o $@ tests/test_shim.cpp -Lbuild -lklvr_openvr_null -Wl,-rpath,'$(TEST_RPATH)' -lpthread

build/test_hand_bindings: tests/test_hand_bindings.cpp $(SHIM_LIB)
	$(CXX) $(CXXFLAGS) -Iplatform -o $@ $< -Lbuild -lklvr_openvr_null -Wl,-rpath,'$(TEST_RPATH)' -lpthread

build/test_optical_skeleton: tests/test_optical_skeleton.cpp $(SHIM_LIB)
	$(CXX) $(CXXFLAGS) -Iplatform -o $@ $< -Lbuild -lklvr_openvr_null -Wl,-rpath,'$(TEST_RPATH)' -lpthread

build/test_skeleton_reference: tests/test_skeleton_reference.cpp $(SHIM_LIB)
	$(CXX) $(CXXFLAGS) -Iplatform -o $@ $< -Lbuild -lklvr_openvr_null -Wl,-rpath,'$(TEST_RPATH)' -lpthread

build/test_finger_splay: tests/test_finger_splay.cpp $(SHIM_LIB)
	$(CXX) $(CXXFLAGS) -Iplatform -o $@ $< -Lbuild -lklvr_openvr_null -Wl,-rpath,'$(TEST_RPATH)' -lpthread

build/test_skeletal_pose: tests/test_skeletal_pose.cpp $(SHIM_LIB)
	$(CXX) $(CXXFLAGS) -Iplatform -o $@ $< -Lbuild -lklvr_openvr_null -Wl,-rpath,'$(TEST_RPATH)' -lpthread

build/test_hand_actions: tests/test_hand_actions.cpp $(SHIM_LIB)
	$(CXX) $(CXXFLAGS) -Iplatform -o $@ $< -Lbuild -lklvr_openvr_null -Wl,-rpath,'$(TEST_RPATH)' -lpthread

build/test_optical_weapon_context: tests/test_optical_weapon_context.cpp $(SHIM_LIB)
	$(CXX) $(CXXFLAGS) -Iplatform -o $@ $< -Lbuild -lklvr_openvr_null -Wl,-rpath,'$(TEST_RPATH)' -lpthread

build/test_optical_fire_pulses: tests/test_optical_fire_pulses.cpp $(SHIM_LIB)
	$(CXX) $(CXXFLAGS) -DFIRE_HISTORY -Iplatform -o $@ $< -Lbuild -lklvr_openvr_null -Wl,-rpath,'$(TEST_RPATH)' -lpthread

build/test_room_input_recovery: tests/test_room_input_recovery.cpp $(SHIM_LIB)
	$(CXX) $(CXXFLAGS) -Iplatform -o $@ $< -Lbuild -lklvr_openvr_null -Wl,-rpath,'$(TEST_RPATH)' -lpthread

build/test_position_input_recovery: tests/test_position_input_recovery.cpp $(SHIM_LIB)
	$(CXX) $(CXXFLAGS) -Iplatform -o $@ $< -Lbuild -lklvr_openvr_null -Wl,-rpath,'$(TEST_RPATH)' -lpthread

build/test_hand_locomotion: tests/test_hand_locomotion.cpp $(SHIM_LIB)
	$(CXX) $(CXXFLAGS) -Iplatform -o $@ $< -Lbuild -lklvr_openvr_null -Wl,-rpath,'$(TEST_RPATH)' -lpthread

build/test_room_teleport: tests/test_room_teleport.cpp $(SHIM_LIB)
	$(CXX) $(CXXFLAGS) -Iplatform -o $@ $< -Lbuild -lklvr_openvr_null -Wl,-rpath,'$(TEST_RPATH)' -lpthread

build/test_separate_teleport_pose: tests/test_separate_teleport_pose.cpp $(SHIM_LIB)
	$(CXX) $(CXXFLAGS) -Iplatform -o $@ $< -Lbuild -lklvr_openvr_null -Wl,-rpath,'$(TEST_RPATH)' -lpthread

# Airlock: the Fallout 4 VR shim pack (docs/FALLOUT4VR.md, step 10). test_defaults holds the shim to what Alyx got
# before the pack with no knob set; test_fo4vr_pack runs each knob, once per mode; test_threads drives the shim from
# a polling, two submitting and a haptics thread at once.
build/test_defaults: tests/test_defaults.cpp $(SHIM_LIB)
	$(CXX) $(CXXFLAGS) -Iplatform -o $@ $< -Lbuild -lklvr_openvr_null -Wl,-rpath,'$(TEST_RPATH)' -lpthread

build/test_fo4vr_pack: tests/test_fo4vr_pack.cpp $(SHIM_LIB)
	$(CXX) $(CXXFLAGS) -Iplatform -o $@ $< -Lbuild -lklvr_openvr_null -Wl,-rpath,'$(TEST_RPATH)' -lpthread

build/test_threads: tests/test_threads.cpp $(SHIM_LIB)
	$(CXX) $(CXXFLAGS) -Iplatform -o $@ $< -Lbuild -lklvr_openvr_null -Wl,-rpath,'$(TEST_RPATH)' -lpthread

# The same stress test with the shim and the null platform built under ThreadSanitizer, where any data race fails
# the run. `make test` uses it when build/tsan/probe shows the compiler can build and run one.
TSAN_FLAGS = -fsanitize=thread -O1 -g
TSAN_LIB   = build/tsan/$(notdir $(SHIM_LIB))
TSAN_OBJ   = $(SRC:src/%.cpp=build/tsan/%.o) build/tsan/klvr_platform_null.o
TSAN_RUN   = TSAN_OPTIONS="halt_on_error=1 exitcode=66 $(TSAN_OPTIONS)"

build/tsan/%.o: src/%.cpp src/*.h src/generated/*
	@mkdir -p build/tsan
	$(CXX) $(CXXFLAGS) $(TSAN_FLAGS) -c $< -o $@

build/tsan/klvr_platform_null.o: platform/klvr_platform_null.c platform/klvr_platform_null.h src/klvr_platform.h
	@mkdir -p build/tsan
	$(CC) $(CFLAGS) $(TSAN_FLAGS) -c $< -o $@

$(TSAN_LIB): $(TSAN_OBJ)
	$(CXX) $(SHARED_FLAGS) $(TSAN_FLAGS) -o $@ $^ -lpthread

build/tsan/test_threads: tests/test_threads.cpp $(TSAN_LIB)
	$(CXX) $(CXXFLAGS) $(TSAN_FLAGS) -Iplatform -o $@ $< -Lbuild/tsan -lklvr_openvr_null -Wl,-rpath,'$(TEST_RPATH)' -lpthread

build/tsan/probe:
	@mkdir -p build/tsan
	@printf 'int main(void) { return 0; }\n' > build/tsan/probe.c
	@$(CC) -fsanitize=thread build/tsan/probe.c -o $@ 2>/dev/null && ./$@ || (rm -f $@; false)

test-threads: build/test_threads
	cd tests && ../build/test_threads alyx && ../build/test_threads fo4vr
	@if $(MAKE) -s build/tsan/probe >/dev/null 2>&1; then \
	  $(MAKE) build/tsan/test_threads && cd tests && \
	  $(TSAN_RUN) ../build/tsan/test_threads alyx && $(TSAN_RUN) ../build/tsan/test_threads fo4vr; \
	else echo "test-threads: this compiler has no working ThreadSanitizer; the stress test ran plain only"; fi

test: build/test_shim build/test_defaults build/test_fo4vr_pack build/test_threads
	cd tests && ../build/test_shim
	cd tests && ../build/test_defaults
	cd tests && ../build/test_fo4vr_pack on && ../build/test_fo4vr_pack fallback && ../build/test_fo4vr_pack bad
	$(MAKE) test-threads

regen:
	python3 tools/gen_vtables.py $(OPENVR_REPO)
	python3 tools/gen_hand_poses.py $(STEAMVR_UNITY_REPO)

# ---- Airlock: Windows x86-64, vrclient_x64.dll with a null display -----------------------------------------------
# The OpenVR runtime a Windows game's own openvr_api.dll loads from <runtime>\bin\vrclient_x64.dll, for the game in the
# Mac's CrossOver bottle (docs/FALLOUT4VR.md, section 4, steps 2 and 5): the shim's sources with
# platform/klvr_platform_win32.c (shows nothing, accepts D3D11 frames and drops them) and
# platform/klvr_vrclient_win32.cpp (VRClientCoreFactory, IVRClientCore_003). Needs mingw-w64 (brew install mingw-w64).
# Linked statically, so it imports system DLLs only. Everything it builds stays under build/win64/.
#   make win64 VULKAN_INCLUDE=...                       build/win64/vrclient_x64.dll and test_win_vrclient.exe
#   make win64-test VULKAN_INCLUDE=... WINE="<wine>"    run the test exe under that Wine command
WIN_CXX   ?= x86_64-w64-mingw32-g++
WIN_CC    ?= x86_64-w64-mingw32-gcc
WIN_DEFS   = -DOPENVR_BUILD_STATIC -D__USE_MINGW_ANSI_STDIO=1 -D_WIN32_WINNT=0x0601
# The DLL keeps its debug info (for symbolising a crash address from wine.log) but no absolute build paths: the
# source tree becomes "." and the Vulkan headers "vulkan-include", in DWARF and in __FILE__ alike.
WIN_PATHMAP = -ffile-prefix-map=$(CURDIR)=. -ffile-prefix-map=$(abspath $(VULKAN_INCLUDE))=vulkan-include
WIN_CXXFLAGS = -O2 -g $(WIN_PATHMAP) -std=c++17 -Wall -Wextra -Wno-unused-parameter -Wno-attributes \
               -Werror=missing-declarations $(WIN_DEFS) -Isrc -idirafter third_party/openvr -I$(VULKAN_INCLUDE)
WIN_CFLAGS = -O2 -g $(WIN_PATHMAP) -std=gnu11 -Wall -Wextra -Wno-attributes $(WIN_DEFS)
WIN_NM    ?= x86_64-w64-mingw32-nm
WIN_LDFLAGS = -static -static-libgcc -static-libstdc++ -Wl,--no-insert-timestamp
# No weak symbols in this build (see tools/win_stubs.py): klvr_registry.cpp is replaced by klvr_registry_win.cpp, its
# vtables without the stubs of the methods the other objects define.
WIN_IMPL_OBJ = $(filter-out build/win64/klvr_registry.o,$(SRC:src/%.cpp=build/win64/%.o)) \
               build/win64/klvr_platform_win32.o build/win64/klvr_control_win32.o build/win64/klvr_vrclient_win32.o
WIN_OBJ    = $(WIN_IMPL_OBJ) build/win64/klvr_registry_win.o

build/win64/%.o: src/%.cpp src/*.h src/generated/*
	@mkdir -p build/win64
	$(WIN_CXX) $(WIN_CXXFLAGS) -c $< -o $@

build/win64/klvr_registry_win.cpp: src/generated/klvr_vtables.inc tools/win_stubs.py $(WIN_IMPL_OBJ)
	$(WIN_NM) -C $(WIN_IMPL_OBJ) > build/win64/impl.nm
	python3 tools/win_stubs.py src/generated/klvr_vtables.inc build/win64/impl.nm $@

build/win64/klvr_registry_win.o: build/win64/klvr_registry_win.cpp src/*.h src/generated/*
	$(WIN_CXX) $(WIN_CXXFLAGS) -c $< -o $@

build/win64/klvr_platform_win32.o: platform/klvr_platform_win32.c platform/klvr_platform_win32.h platform/klvr_control_win32.h \
                                   src/klvr_platform.h
	@mkdir -p build/win64
	$(WIN_CC) $(WIN_CFLAGS) -c $< -o $@

# The live control channel (KLVR_HOST_CONTROL): its parser and state, in the DLL and, on their own, in the test.
build/win64/klvr_control_win32.o: platform/klvr_control_win32.c platform/klvr_control_win32.h src/klvr_platform.h
	@mkdir -p build/win64
	$(WIN_CC) $(WIN_CFLAGS) -c $< -o $@

build/win64/klvr_vrclient_win32.o: platform/klvr_vrclient_win32.cpp platform/klvr_platform_win32.h src/*.h src/generated/*
	@mkdir -p build/win64
	$(WIN_CXX) $(WIN_CXXFLAGS) -c $< -o $@

build/win64/vrclient_x64.dll: $(WIN_OBJ) platform/vrclient_x64.def
	$(WIN_CXX) -shared -o $@ $(WIN_OBJ) platform/vrclient_x64.def $(WIN_LDFLAGS)

build/win64/test_win_vrclient.exe: tests/test_win_vrclient.cpp build/win64/klvr_control_win32.o platform/klvr_control_win32.h
	@mkdir -p build/win64
	$(WIN_CXX) $(WIN_CXXFLAGS) -o $@ $< build/win64/klvr_control_win32.o $(WIN_LDFLAGS)

win64: build/win64/vrclient_x64.dll build/win64/test_win_vrclient.exe

# The exe by its absolute path (CrossOver's wine does not take a relative one); it loads the DLL beside it.
win64-test: win64
	$(WINE) "$(CURDIR)/build/win64/test_win_vrclient.exe" vrclient_x64.dll

clean:
	rm -rf build

.PHONY: all test test-threads regen clean win64 win64-test
