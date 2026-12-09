YOSYS_SRC ?= deps/yosys
OPENSTA ?= deps/OpenSTA

YOSYS_BUILD := $(abspath $(YOSYS_SRC))/build
YOSYS_CONFIG := $(YOSYS_BUILD)/yosys-config
YOSYS := $(YOSYS_BUILD)/yosys
STA_ROOT := $(abspath $(OPENSTA))
YOSYS_HEADERS = $(wildcard $(YOSYS_BUILD)/share/include/kernel/*.h $(YOSYS_BUILD)/share/include/kernel/netview/*.h)

STA_LIBS = $(STA_ROOT)/build/sta_swig.a $(STA_ROOT)/build/libOpenSTA.a
STA_INC = -I$(STA_ROOT)/include -I$(STA_ROOT)/include/sta -I$(STA_ROOT)/build/include/sta

SRCS = src/opensta_net.cc src/yosys_network.cc src/epoch.cc src/refs.cc src/apply.cc

HAVE_TOOLCHAIN := $(shell printf '#include <tcl.h>\n#include <zlib.h>\n' | $(CXX) -E -x c++ - > /dev/null 2>&1 && echo yes)

all: opensta_net.so

opensta_net.so: $(SRCS) src/trace.inc src/opensta_net.h src/constraints.h src/yosys_network.hh $(STA_LIBS) $(YOSYS_HEADERS) Makefile
ifneq ($(HAVE_TOOLCHAIN),yes)
	$(error tcl.h or zlib.h not found: build inside the toolchain shell, e.g. nix-shell --run "make $(MAKECMDGOALS)")
endif
	$(YOSYS_CONFIG) --build $@ $(SRCS) $(STA_INC) $(STA_LIBS) -lcudd -lz -ltcl -Wl,-Bsymbolic-functions

TRACE_TCL = $(addprefix src/trace/,state.tcl mode.tcl keep.tcl watch.tcl capture.tcl getters.tcl \
	run.tcl apply.tcl guard.tcl write_sdc.tcl handles.tcl install.tcl)

# load order matters, see install.tcl
src/trace.inc: $(TRACE_TCL) Makefile
	{ printf 'R"TCL('; cat $(TRACE_TCL); printf ')TCL"\n'; } > $@

# yosys builds in its own nix shell
.PHONY: deps yosys opensta
deps: yosys opensta

yosys:
	cd $(YOSYS_SRC) && nix develop -c sh -c "test -f build/build.ninja || cmake -B build -G Ninja -DCMAKE_BUILD_TYPE=Release"
	cd $(YOSYS_SRC) && nix develop -c cmake --build build

opensta:
	test -f $(OPENSTA)/build/build.ninja || cmake -S $(OPENSTA) -B $(OPENSTA)/build -G Ninja -DCMAKE_BUILD_TYPE=RelWithDebInfo -DCMAKE_POSITION_INDEPENDENT_CODE=ON
	cmake --build $(OPENSTA)/build

.PHONY: smoke
smoke: opensta_net.so
	$(YOSYS) -m ./opensta_net.so -p 'opensta_net -eval report_units'

.PHONY: test
test: opensta_net.so
	bash test/run.sh
	bash conformance/run.sh

.PHONY: fuzz
fuzz: opensta_net.so
	YOSYS=$(YOSYS) FZ_LIB=$(STA_ROOT)/test/nangate45/Nangate45_typ.lib python3 fuzz/fuzz.py fuzz/out 1 200

.PHONY: clean
clean:
	rm -f opensta_net.so src/trace.inc
	rm -rf conformance/out test/out fuzz/out
