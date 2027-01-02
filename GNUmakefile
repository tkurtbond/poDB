# GNUmakefile for poDB, built with the installed poc.
#
#   make                 build the poDB libraries under each size model, with
#                        and without debug information (-g)
#   make install         install them in $(POCLIBDIR), ~/.local/lib/poc by default
#   make uninstall       remove them from $(POCLIBDIR)
#   make check           the tests that need no server, under each size model
#   make check-postgres  the tests that need the PostgreSQL test cluster
#   make check-all       check and check-postgres
#   make check-valgrind  each driver under valgrind, for leaks and memory errors
#   make clean           remove build/
#
# DbSqlite is always built, so there is always at least one driver: the
# build stops if SQLite 3.37 or later (for sqlite3_changes64) is not found.
# If pkg-config knows no sqlite3, /usr/include/sqlite3.h is looked for
# instead, since a system's own SQLite may have no .pc file.  Giving
# SQLITE_FLAGS skips the test.  clean and uninstall do not need SQLite.
#
# Each other driver is built only if its database's library is there.
#
# DbPostgres needs libpq 17 or later (for PQclosePrepared), with its header
# and link library.  If pkg-config does not find that, the build leaves out
# db-postgres, the checks build their programs without DbPostgres, and the
# PostgreSQL checks are skipped.  POSTGRES=yes or POSTGRES=no overrides the
# test.
#
# DbEmbersql needs EmberSQL, and is left out in the same way if pkg-config
# does not find it.  EMBERSQL=yes or EMBERSQL=no overrides the test.
#
# DbDuckdb needs DuckDB 2.0 or later.  Its release archive has no .pc file,
# so DUCKDB_DIR names the directory it was unpacked in, with duckdb.h and
# libduckdb.so; without that, pkg-config is asked for duckdb.  If neither
# finds it, it is left out in the same way.  DUCKDB=yes or DUCKDB=no overrides
# the test.
#
# DbTenonsql needs TenonSQL, and is left out in the same way if pkg-config
# does not find it.  TENONSQL=yes or TENONSQL=no overrides the test.
#
# The include and library directories of libpq, SQLite, EmberSQL and TenonSQL come
# from pkg-config (on the BSDs they are under /usr/local or /usr/pkg), and
# SQLITE_FLAGS, PQ_FLAGS, EMBERSQL_FLAGS, DUCKDB_FLAGS and TENONSQL_FLAGS, as
# poc arguments, override them.
#
# Modules compiled under -O2 cannot be mixed with modules compiled under -OC,
# so each size model builds separately: the libraries in
# build/lib/<triple>/<variant>/ (where poc puts them; a variant is O2, OC,
# O2-g or OC-g), the test programs in build/<model>/test/.  Test programs
# take Db and the drivers from the libraries, never from src/, so the
# checks test what is installed.

POC ?= poc
MODELS ?= O2 OC
BUILD := build
POCFLAGS ?= -trap-location
PREFIX ?= $(HOME)/.local
POCLIBDIR ?= $(PREFIX)/lib/poc

# An installed library on POC_LIBRARY_PATH would be taken in place of this
# checkout's source, or would stop the build if another poc wrote it.
unexport POC_LIBRARY_PATH

# A library records the poc that built it, and another poc refuses it, so
# each library depends on poc itself.
POCBIN := $(shell command -v $(POC))

TOP := $(abspath .)

LIBDIR := $(BUILD)/lib
DB_SOURCES := src/Db.Mod src/DbCStrings.Mod
SQLITE_SOURCES := src/DbSqlite.Mod
POSTGRES_SOURCES := src/DbPostgres.Mod src/DbPostgres.c
EMBERSQL_SOURCES := src/DbEmbersql.Mod src/DbEmbersql.c
DUCKDB_SOURCES := src/DbDuckdb.Mod src/DbDuckdb.c
TENONSQL_SOURCES := src/DbTenonsql.Mod src/DbTenonsql.c
ALL_LIBRARIES := db db-sqlite db-postgres db-embersql db-duckdb db-tenonsql

# SQLite is required, except by goals that only delete files.
# SQLITE_FOUND is yes when pkg-config finds SQLite 3.37 or later, or knows no
# SQLite but its header is in /usr/include.
ifndef SQLITE_FLAGS
ifneq ($(filter-out clean uninstall,$(or $(MAKECMDGOALS),all)),)
SQLITE_FOUND := $(shell if pkg-config --exists sqlite3 2>/dev/null; \
  then pkg-config --exists 'sqlite3 >= 3.37' && echo yes; \
  else test -f /usr/include/sqlite3.h && echo yes; fi)
ifneq ($(SQLITE_FOUND),yes)
$(error poDB needs SQLite 3.37 or later and its development files (sqlite-devel), which were not found; if they are somewhere unusual, set SQLITE_FLAGS)
endif
endif
endif

# POSTGRES is yes when pkg-config finds libpq 17 or later.
ifndef POSTGRES
POSTGRES := $(shell pkg-config --exists 'libpq >= 17' 2>/dev/null && echo yes || echo no)
endif

# EMBERSQL is yes when pkg-config finds EmberSQL.
ifndef EMBERSQL
EMBERSQL := $(shell pkg-config --exists embersql 2>/dev/null && echo yes || echo no)
endif

# DUCKDB is yes when DUCKDB_DIR holds DuckDB or pkg-config finds it.
# DUCKDB_FOUND is DUCKDB_DIR if DuckDB's header and library are both in it.
DUCKDB_FOUND := $(if $(DUCKDB_DIR),$(if $(wildcard $(DUCKDB_DIR)/duckdb.h),$(if \
  $(wildcard $(DUCKDB_DIR)/libduckdb.*),$(DUCKDB_DIR))))
ifndef DUCKDB
ifneq ($(DUCKDB_FOUND),)
DUCKDB := yes
else
DUCKDB := $(shell pkg-config --exists 'duckdb >= 2.0' 2>/dev/null && echo yes || echo no)
endif
endif

# TENONSQL is yes when pkg-config finds TenonSQL.
ifndef TENONSQL
TENONSQL := $(shell pkg-config --exists tenonsql 2>/dev/null && echo yes || echo no)
endif

# $(call pkg-flags,<package>,<fallback libraries>) gives pkg-config's flags
# for <package> as poc arguments: each C flag after -c-flag, each linker flag
# after -link.  Without the package's .pc file it gives the fallback.
# NetBSD's run-time linker does not search /usr/pkg/lib, so there each -L
# directory is also a run path; the libraries record it, and a program
# linked with them gets it too.
NETBSD := $(filter NetBSD,$(shell uname -s))
comma := ,
pkg-flags = $(foreach f,$(shell pkg-config --cflags $(1) 2>/dev/null),-c-flag $(f)) \
  $(call link-flags,$(or $(shell pkg-config --libs $(1) 2>/dev/null),$(2)))
# $(call link-flags,<linker flags>) puts -link before each, and on NetBSD adds
# a run path for each -L directory that has none among them.
link-flags = $(foreach f,$(1),-link $(f) $(if $(NETBSD),$(call run-path,$(patsubst -L%,%,$(filter -L%,$(f))),$(1))))
run-path = $(if $(1),$(if $(filter -Wl$(comma)-R$(1),$(2)),,-link -Wl$(comma)-R$(1)))

ifndef SQLITE_FLAGS
SQLITE_FLAGS := $(strip $(call pkg-flags,sqlite3,-lsqlite3))
endif
LIBRARIES := $(ALL_LIBRARIES)
ifeq ($(POSTGRES),yes)
ifndef PQ_FLAGS
PQ_FLAGS := $(strip $(call pkg-flags,libpq,-lpq))
endif
else ifeq ($(POSTGRES),no)
LIBRARIES := $(filter-out db-postgres,$(LIBRARIES))
PQ_FLAGS :=
else
$(error POSTGRES must be yes or no, not "$(POSTGRES)")
endif
# EmberSQL installs itself in ~/.local by default, which no run-time linker
# searches, so its library directory is always a run path too.
ifeq ($(EMBERSQL),yes)
ifndef EMBERSQL_FLAGS
EMBERSQL_FLAGS := $(strip $(call pkg-flags,embersql,-lembersql) \
  $(foreach d,$(shell pkg-config --libs-only-L embersql 2>/dev/null),-link -Wl$(comma)-rpath$(comma)$(abspath $(patsubst -L%,%,$(d)))))
endif
else ifeq ($(EMBERSQL),no)
LIBRARIES := $(filter-out db-embersql,$(LIBRARIES))
else
$(error EMBERSQL must be yes or no, not "$(EMBERSQL)")
endif
# DuckDB's directory is a run path for the same reason.
ifeq ($(DUCKDB),yes)
ifndef DUCKDB_FLAGS
ifneq ($(DUCKDB_FOUND),)
DUCKDB_FLAGS := -c-flag -I$(abspath $(DUCKDB_FOUND)) -link -L$(abspath $(DUCKDB_FOUND)) -link -lduckdb \
  -link -Wl$(comma)-rpath$(comma)$(abspath $(DUCKDB_FOUND))
else
DUCKDB_FLAGS := $(strip $(call pkg-flags,duckdb,-lduckdb) \
  $(foreach d,$(shell pkg-config --libs-only-L duckdb 2>/dev/null),-link -Wl$(comma)-rpath$(comma)$(abspath $(patsubst -L%,%,$(d)))))
endif
endif
else ifeq ($(DUCKDB),no)
LIBRARIES := $(filter-out db-duckdb,$(LIBRARIES))
else
$(error DUCKDB must be yes or no, not "$(DUCKDB)")
endif
# TenonSQL too installs itself in ~/.local by default.
ifeq ($(TENONSQL),yes)
ifndef TENONSQL_FLAGS
TENONSQL_FLAGS := $(strip $(call pkg-flags,tenonsql,-ltenonsql) \
  $(foreach d,$(shell pkg-config --libs-only-L tenonsql 2>/dev/null),-link -Wl$(comma)-rpath$(comma)$(abspath $(patsubst -L%,%,$(d)))))
endif
else ifeq ($(TENONSQL),no)
LIBRARIES := $(filter-out db-tenonsql,$(LIBRARIES))
else
$(error TENONSQL must be yes or no, not "$(TENONSQL)")
endif
VARIANTS := $(MODELS) $(addsuffix -g,$(MODELS))

# $(call variant-flags,<variant>) gives poc's flags for a variant: O2-g gives
# -O2 -g.
variant-flags = -$(firstword $(subst -, ,$(1))) $(if $(filter %-g,$(1)),-g)

.PHONY: all install uninstall check check-postgres check-all check-valgrind clean \
        $(addprefix check-,$(MODELS)) $(addprefix check-postgres-,$(MODELS))

all: $(foreach v,$(VARIANTS),$(foreach l,$(LIBRARIES),$(LIBDIR)/$(l)-$(v).stamp))
ifneq ($(POSTGRES),yes)
	@echo "poDB: libpq 17 or later was not found, so db-postgres was not built."
endif
ifneq ($(EMBERSQL),yes)
	@echo "poDB: EmberSQL was not found, so db-embersql was not built."
endif
ifneq ($(DUCKDB),yes)
	@echo "poDB: DuckDB was not found ($(if $(DUCKDB_DIR),DUCKDB_DIR is $(DUCKDB_DIR),DUCKDB_DIR is not set)), so db-duckdb was not built."
endif
ifneq ($(TENONSQL),yes)
	@echo "poDB: TenonSQL was not found, so db-tenonsql was not built."
endif

# install copies each library, in each variant, into $(POCLIBDIR).  A
# program then finds them with -library-path $(POCLIBDIR); installed in
# poc's own directory (POCLIBDIR=/usr/lib/poc, as root) it finds them with
# none.
define newline


endef

install: all
	$(foreach v,$(VARIANTS),$(foreach l,$(LIBRARIES),$(POC) $(call variant-flags,$(v)) \
	  -library-path $(LIBDIR) -install-library $(l) -output-dir $(POCLIBDIR)$(newline)))

# uninstall removes from $(POCLIBDIR)/<triple>/<variant> what install put
# there: each library's .library, .a and .so (.so.0.0 on OpenBSD), and each
# module's .sym and .owner.  It leaves other libraries' files alone, and
# removes a directory only when nothing is left in it.  The triple is poc's
# target.
MODULES := $(basename $(notdir $(filter %.Mod,$(DB_SOURCES) $(SQLITE_SOURCES) $(POSTGRES_SOURCES) $(EMBERSQL_SOURCES) \
  $(DUCKDB_SOURCES) $(TENONSQL_SOURCES))))
INSTALLED_FILES := $(foreach l,$(ALL_LIBRARIES),$(l).library lib$(l).a lib$(l).so lib$(l).so.0.0) \
  $(foreach m,$(MODULES),$(m).sym $(m).owner)

uninstall:
	@triple=$$($(POC) -version | sed -n 's/^target \([^ ]*\).*/\1/p'); \
	if [ -z "$$triple" ]; then echo "uninstall: cannot get the target from $(POC) -version" >&2; exit 1; fi; \
	for v in $(VARIANTS); do \
	  dir=$(POCLIBDIR)/$$triple/$$v; \
	  if [ -d "$$dir" ]; then \
	    echo "cd $$dir && rm -f $(INSTALLED_FILES)"; \
	    (cd "$$dir" && rm -f $(INSTALLED_FILES)) || exit 1; \
	    rmdir "$$dir" 2>/dev/null || :; \
	  fi; \
	done; \
	rmdir $(POCLIBDIR)/$$triple 2>/dev/null || :; \
	rmdir $(POCLIBDIR) 2>/dev/null || :

check: $(addprefix check-,$(MODELS))

check-all: check check-postgres

# check-postgres runs against $$PODB_PG_URL if it is set.  Otherwise it starts
# the test cluster in build/pgdata, runs the tests and stops the cluster,
# whether or not they pass.
ifeq ($(POSTGRES),yes)
check-postgres: all
	@if [ -n "$$PODB_PG_URL" ]; then \
	  $(MAKE) --no-print-directory $(addprefix check-postgres-,$(MODELS)); \
	else \
	  test/pg-start.sh || exit 1; \
	  $(MAKE) --no-print-directory $(addprefix check-postgres-,$(MODELS)); status=$$?; \
	  test/pg-stop.sh; exit $$status; \
	fi
else
check-postgres: all
	@echo "== SKIPPED: the PostgreSQL checks, because db-postgres was not built"
endif

# check-valgrind runs Conformance (-O2) under valgrind with each driver and
# fails on a memory error or on any block still allocated at exit that is
# not the collector's own, so a statement or result the driver forgot to
# free fails it.  test/valgrind.supp hides the reports that poc's
# conservative collector causes.  It starts and stops the test cluster as
# check-postgres does.  With EmberSQL it runs TestEmbersql, and
# test/valgrind-embersql.sh picks out the reports that matter.
#
# Fedora sets DEBUGINFOD_URLS, and valgrind then downloads debug information
# for every library, which can take many minutes, so it is emptied here.
check-valgrind: export DEBUGINFOD_URLS :=
VALGRIND := valgrind -q --leak-check=full --show-leak-kinds=all --errors-for-leak-kinds=all \
  --error-exitcode=1 --suppressions=test/valgrind.supp

check-valgrind: check-O2
	@echo "== conformance under valgrind, SQLite (-O2)"
	$(VALGRIND) $(BUILD)/O2/test/Conformance sqlite::memory: > $(BUILD)/O2/test/Conformance-valgrind.out
	diff -u test/Conformance.expected $(BUILD)/O2/test/Conformance-valgrind.out
ifeq ($(POSTGRES),yes)
	@echo "== conformance under valgrind, PostgreSQL (-O2)"
	@if [ -n "$$PODB_PG_URL" ]; then started=; else test/pg-start.sh || exit 1; started=yes; fi; \
	$(VALGRIND) $(BUILD)/O2/test/Conformance "$$(test/pg-url.sh)" > $(BUILD)/O2/test/Conformance-valgrind.out; \
	status=$$?; \
	if [ -n "$$started" ]; then test/pg-stop.sh; fi; \
	[ $$status -eq 0 ] && diff -u test/Conformance.expected $(BUILD)/O2/test/Conformance-valgrind.out
else
	@echo "== SKIPPED: conformance under valgrind, PostgreSQL, because db-postgres was not built"
endif
ifeq ($(EMBERSQL),yes)
	@echo "== EmberSQL only, under valgrind (-O2)"
	rm -f $(BUILD)/O2/test/valgrind.fdb
	test/valgrind-embersql.sh $(BUILD)/O2/test/valgrind-embersql.log \
	  $(BUILD)/O2/test/TestEmbersql embersql:$(BUILD)/O2/test/valgrind.fdb > $(BUILD)/O2/test/TestEmbersql-valgrind.out
	diff -u test/TestEmbersql.expected $(BUILD)/O2/test/TestEmbersql-valgrind.out
else
	@echo "== SKIPPED: EmberSQL under valgrind, because db-embersql was not built"
endif
ifeq ($(DUCKDB),yes)
	@echo "== DuckDB only, under valgrind (-O2)"
	rm -f $(BUILD)/O2/test/valgrind.duckdb*
	$(VALGRIND) $(BUILD)/O2/test/TestDuckdb $(BUILD)/O2/test/valgrind.duckdb > $(BUILD)/O2/test/TestDuckdb-valgrind.out
	diff -u test/TestDuckdb.expected $(BUILD)/O2/test/TestDuckdb-valgrind.out
else
	@echo "== SKIPPED: DuckDB under valgrind, because db-duckdb was not built"
endif
ifeq ($(TENONSQL),yes)
	@echo "== TenonSQL only, under valgrind (-O2)"
	rm -f $(BUILD)/O2/test/valgrind.tenon*
	$(VALGRIND) $(BUILD)/O2/test/TestTenonsql $(BUILD)/O2/test/valgrind.tenon > $(BUILD)/O2/test/TestTenonsql-valgrind.out
	diff -u test/TestTenonsql.expected $(BUILD)/O2/test/TestTenonsql-valgrind.out
else
	@echo "== SKIPPED: TenonSQL under valgrind, because db-tenonsql was not built"
endif

clean:
	rm -rf $(BUILD)

# $(call build-library,<variant>,<name>,<sources>,<extra poc arguments>)
define build-library
mkdir -p $(LIBDIR) && cd $(LIBDIR) && $(POC) $(call variant-flags,$(1)) $(POCFLAGS) -library-path . $(4) \
  -library $(2) $(addprefix $(TOP)/,$(3))
touch $@
endef

# The stem is the variant.  db-%.stamp also matches db-sqlite-O2.stamp, but
# GNU make takes the rule with the shorter stem, db-sqlite-%.stamp.
$(LIBDIR)/db-sqlite-%.stamp: $(SQLITE_SOURCES) $(LIBDIR)/db-%.stamp $(POCBIN)
	$(call build-library,$*,db-sqlite,$(SQLITE_SOURCES),$(SQLITE_FLAGS))

# poc finds DbPostgres.c beside DbPostgres.Mod and compiles it as the
# module's C part, so only the module is named.
$(LIBDIR)/db-postgres-%.stamp: $(POSTGRES_SOURCES) $(LIBDIR)/db-%.stamp $(POCBIN)
	$(call build-library,$*,db-postgres,src/DbPostgres.Mod,$(PQ_FLAGS))

$(LIBDIR)/db-embersql-%.stamp: $(EMBERSQL_SOURCES) $(LIBDIR)/db-%.stamp $(POCBIN)
	$(call build-library,$*,db-embersql,src/DbEmbersql.Mod,$(EMBERSQL_FLAGS))

$(LIBDIR)/db-duckdb-%.stamp: $(DUCKDB_SOURCES) $(LIBDIR)/db-%.stamp $(POCBIN)
	$(call build-library,$*,db-duckdb,src/DbDuckdb.Mod,$(DUCKDB_FLAGS))

$(LIBDIR)/db-tenonsql-%.stamp: $(TENONSQL_SOURCES) $(LIBDIR)/db-%.stamp $(POCBIN)
	$(call build-library,$*,db-tenonsql,src/DbTenonsql.Mod,$(TENONSQL_FLAGS))

$(LIBDIR)/db-%.stamp: $(DB_SOURCES) $(POCBIN)
	$(call build-library,$*,db,$(DB_SOURCES))

# $(call build-program,<model>,<source>,<extra poc arguments>) builds the
# program whose module is in <source> into build/<model>/test/, named after
# the module.  It finds modules beside <source> and in the libraries.
define build-program
cd $(dir $(2)) && $(POC) -$(1) $(POCFLAGS) -library-path $(TOP)/$(LIBDIR) \
  -output-dir $(TOP)/$(BUILD)/$(1)/test \
  -o $(TOP)/$(BUILD)/$(1)/test/$(basename $(notdir $(2))) \
  $(3) $(notdir $(2))
endef

# DbDemo and Conformance import every driver they can use, so that each
# registers itself.  Without one of the driver libraries the checks build them
# from a copy with the missing drivers taken out of the import list.  The
# copy's directory is named for what is missing, so that building with other
# drivers does not find an old copy.
# $(call any-driver-source,<model>,<source>) gives the source to build.
MISSING := $(if $(filter no,$(POSTGRES)),DbPostgres) $(if $(filter no,$(EMBERSQL)),DbEmbersql) \
  $(if $(filter no,$(DUCKDB)),DbDuckdb) $(if $(filter no,$(TENONSQL)),DbTenonsql)
ifeq ($(strip $(MISSING)),)
any-driver-source = $(2)
else
SOME_DRIVERS := without$(subst $() ,,$(foreach d,$(MISSING),-$(d)))
any-driver-source = $(BUILD)/$(1)/$(SOME_DRIVERS)/$(notdir $(2))

define remove-drivers
@mkdir -p $(dir $@)
sed $(foreach d,$(MISSING),-e '/^IMPORT /s/, $(d)\([,;]\)/\1/') $< > $@
! grep '^IMPORT ' $@ | grep $(foreach d,$(MISSING),-e $(d))
endef

$(BUILD)/%/$(SOME_DRIVERS)/DbDemo.Mod: examples/DbDemo.Mod
	$(remove-drivers)

$(BUILD)/%/$(SOME_DRIVERS)/Conformance.Mod: test/Conformance.Mod
	$(remove-drivers)

$(BUILD)/%/$(SOME_DRIVERS)/TestDataVersion.Mod: test/TestDataVersion.Mod
	$(remove-drivers)
endif

# check-<model> runs every test that needs no server under <model>.
$(addprefix check-,$(MODELS)): check-%: $(addprefix $(LIBDIR)/,$(addsuffix -%.stamp,$(LIBRARIES))) \
  $(call any-driver-source,%,examples/DbDemo.Mod) $(call any-driver-source,%,test/Conformance.Mod) \
  $(call any-driver-source,%,test/TestDataVersion.Mod)
	@echo "== smoke test (-$*)"
	$(call build-program,$*,test/SmokeSqlite.Mod,$(SQLITE_FLAGS))
	$(BUILD)/$*/test/SmokeSqlite > $(BUILD)/$*/test/SmokeSqlite.out
	pkg-config --modversion sqlite3 | diff -u - $(BUILD)/$*/test/SmokeSqlite.out
	@echo "== Db unit tests (-$*)"
	$(call build-program,$*,test/TestDb.Mod)
	$(BUILD)/$*/test/TestDb > $(BUILD)/$*/test/TestDb.out
	diff -u test/TestDb.expected $(BUILD)/$*/test/TestDb.out
	@echo "== DbDemo against the libraries (-$*)"
	$(call build-program,$*,$(call any-driver-source,$*,examples/DbDemo.Mod))
	$(BUILD)/$*/test/DbDemo sqlite::memory: > $(BUILD)/$*/test/DbDemo.out
	diff -u test/DbDemo.expected $(BUILD)/$*/test/DbDemo.out
	rm -f $(BUILD)/$*/test/demo.db
	$(BUILD)/$*/test/DbDemo sqlite:$(BUILD)/$*/test/demo.db > $(BUILD)/$*/test/DbDemo.out
	$(BUILD)/$*/test/DbDemo sqlite:$(BUILD)/$*/test/demo.db >> $(BUILD)/$*/test/DbDemo.out
	cat test/DbDemo.expected test/DbDemo.expected | diff -u - $(BUILD)/$*/test/DbDemo.out
	@echo "== DbDemo from source (-$*)"
	cd $(dir $(call any-driver-source,$*,examples/DbDemo.Mod)) && $(POC) -$* $(POCFLAGS) -import-path $(TOP)/src \
	  -output-dir $(TOP)/$(BUILD)/$*/source -o $(TOP)/$(BUILD)/$*/source/DbDemo \
	  $(SQLITE_FLAGS) $(PQ_FLAGS) DbDemo.Mod
	$(BUILD)/$*/source/DbDemo sqlite::memory: | diff -u test/DbDemo.expected -
	@echo "== conformance, SQLite (-$*)"
	$(call build-program,$*,$(call any-driver-source,$*,test/Conformance.Mod))
	$(BUILD)/$*/test/Conformance sqlite::memory: > $(BUILD)/$*/test/Conformance-sqlite.out
	diff -u test/Conformance.expected $(BUILD)/$*/test/Conformance-sqlite.out
	@echo "== DataVersion, SQLite (-$*)"
	$(call build-program,$*,$(call any-driver-source,$*,test/TestDataVersion.Mod))
	rm -f $(BUILD)/$*/test/TestDataVersion.db*
	$(BUILD)/$*/test/TestDataVersion sqlite:$(BUILD)/$*/test/TestDataVersion.db > $(BUILD)/$*/test/TestDataVersion.out
	diff -u test/TestDataVersion.expected $(BUILD)/$*/test/TestDataVersion.out
ifeq ($(EMBERSQL),yes)
	@echo "== conformance, EmberSQL (-$*)"
	rm -f $(BUILD)/$*/test/Conformance.fdb
	$(BUILD)/$*/test/Conformance embersql:$(BUILD)/$*/test/Conformance.fdb > $(BUILD)/$*/test/Conformance-embersql.out
	diff -u test/Conformance.expected $(BUILD)/$*/test/Conformance-embersql.out
	@echo "== EmberSQL only (-$*)"
	$(call build-program,$*,test/TestEmbersql.Mod)
	rm -f $(BUILD)/$*/test/TestEmbersql.fdb
	$(BUILD)/$*/test/TestEmbersql embersql:$(BUILD)/$*/test/TestEmbersql.fdb > $(BUILD)/$*/test/TestEmbersql.out
	diff -u test/TestEmbersql.expected $(BUILD)/$*/test/TestEmbersql.out
else
	@echo "== SKIPPED: the EmberSQL checks (-$*), because db-embersql was not built"
endif
ifeq ($(DUCKDB),yes)
	@echo "== conformance, DuckDB (-$*)"
	$(BUILD)/$*/test/Conformance duckdb::memory: > $(BUILD)/$*/test/Conformance-duckdb.out
	diff -u test/Conformance.expected $(BUILD)/$*/test/Conformance-duckdb.out
	@echo "== DbDemo, DuckDB (-$*)"
	@mkdir -p $(BUILD)/$*/duckdb
	sed '/^IMPORT /s/DbSqlite, DbPostgres;/DbDuckdb;/' examples/DbDemo.Mod > $(BUILD)/$*/duckdb/DbDemo.Mod
	cd $(BUILD)/$*/duckdb && $(POC) -$* $(POCFLAGS) -library-path $(TOP)/$(LIBDIR) -o DbDemo DbDemo.Mod
	rm -f $(BUILD)/$*/test/demo.duckdb*
	$(BUILD)/$*/duckdb/DbDemo duckdb:$(BUILD)/$*/test/demo.duckdb > $(BUILD)/$*/test/DbDemo.out
	$(BUILD)/$*/duckdb/DbDemo duckdb:$(BUILD)/$*/test/demo.duckdb >> $(BUILD)/$*/test/DbDemo.out
	cat test/DbDemo.expected test/DbDemo.expected | diff -u - $(BUILD)/$*/test/DbDemo.out
	@echo "== DuckDB only (-$*)"
	$(call build-program,$*,test/TestDuckdb.Mod)
	rm -f $(BUILD)/$*/test/TestDuckdb.duckdb*
	$(BUILD)/$*/test/TestDuckdb $(BUILD)/$*/test/TestDuckdb.duckdb > $(BUILD)/$*/test/TestDuckdb.out
	diff -u test/TestDuckdb.expected $(BUILD)/$*/test/TestDuckdb.out
else
	@echo "== SKIPPED: the DuckDB checks (-$*), because db-duckdb was not built"
endif
ifeq ($(TENONSQL),yes)
	@echo "== conformance, TenonSQL (-$*)"
	$(BUILD)/$*/test/Conformance tenonsql::memory: > $(BUILD)/$*/test/Conformance-tenonsql.out
	diff -u test/Conformance.expected $(BUILD)/$*/test/Conformance-tenonsql.out
	@echo "== DbDemo, TenonSQL (-$*)"
	@mkdir -p $(BUILD)/$*/tenonsql
	sed '/^IMPORT /s/DbSqlite, DbPostgres;/DbTenonsql;/' examples/DbDemo.Mod > $(BUILD)/$*/tenonsql/DbDemo.Mod
	cd $(BUILD)/$*/tenonsql && $(POC) -$* $(POCFLAGS) -library-path $(TOP)/$(LIBDIR) -o DbDemo DbDemo.Mod
	rm -f $(BUILD)/$*/test/demo.tenon*
	$(BUILD)/$*/tenonsql/DbDemo tenonsql:$(BUILD)/$*/test/demo.tenon > $(BUILD)/$*/test/DbDemo.out
	$(BUILD)/$*/tenonsql/DbDemo tenonsql:$(BUILD)/$*/test/demo.tenon >> $(BUILD)/$*/test/DbDemo.out
	cat test/DbDemo.expected test/DbDemo.expected | diff -u - $(BUILD)/$*/test/DbDemo.out
	@echo "== DataVersion, TenonSQL (-$*)"
	rm -f $(BUILD)/$*/test/TestDataVersion.tenon*
	$(BUILD)/$*/test/TestDataVersion tenonsql:$(BUILD)/$*/test/TestDataVersion.tenon > $(BUILD)/$*/test/TestDataVersion.out
	diff -u test/TestDataVersion.expected $(BUILD)/$*/test/TestDataVersion.out
	@echo "== TenonSQL only (-$*)"
	$(call build-program,$*,test/TestTenonsql.Mod)
	rm -f $(BUILD)/$*/test/TestTenonsql.tenon*
	$(BUILD)/$*/test/TestTenonsql $(BUILD)/$*/test/TestTenonsql.tenon > $(BUILD)/$*/test/TestTenonsql.out
	diff -u test/TestTenonsql.expected $(BUILD)/$*/test/TestTenonsql.out
else
	@echo "== SKIPPED: the TenonSQL checks (-$*), because db-tenonsql was not built"
endif

# check-postgres-<model> runs the PostgreSQL tests under <model>, against
# the URL that test/pg-url.sh prints.
$(addprefix check-postgres-,$(MODELS)): check-postgres-%: $(addprefix $(LIBDIR)/,$(addsuffix -%.stamp,$(LIBRARIES))) \
  $(call any-driver-source,%,examples/DbDemo.Mod) $(call any-driver-source,%,test/Conformance.Mod)
	@echo "== DbDemo, PostgreSQL (-$*)"
	$(call build-program,$*,$(call any-driver-source,$*,examples/DbDemo.Mod))
	$(BUILD)/$*/test/DbDemo "$$(test/pg-url.sh)" > $(BUILD)/$*/test/DbDemo-postgres.out
	$(BUILD)/$*/test/DbDemo "$$(test/pg-url.sh)" >> $(BUILD)/$*/test/DbDemo-postgres.out
	cat test/DbDemo.expected test/DbDemo.expected | diff -u - $(BUILD)/$*/test/DbDemo-postgres.out
	@echo "== conformance, PostgreSQL (-$*)"
	$(call build-program,$*,$(call any-driver-source,$*,test/Conformance.Mod))
	$(BUILD)/$*/test/Conformance "$$(test/pg-url.sh)" > $(BUILD)/$*/test/Conformance-postgres.out
	diff -u test/Conformance.expected $(BUILD)/$*/test/Conformance-postgres.out
	@echo "== PostgreSQL only (-$*)"
	$(call build-program,$*,test/TestPostgres.Mod)
	$(BUILD)/$*/test/TestPostgres "$$(test/pg-url.sh)" > $(BUILD)/$*/test/TestPostgres.out
	diff -u test/TestPostgres.expected $(BUILD)/$*/test/TestPostgres.out
