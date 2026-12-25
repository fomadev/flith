# ==============================================================================
#  FLith 2.0.0 - Makefile multiplateforme (Linux, macOS, Windows/MinGW)
#
#  make              compile bin/flith (ou bin/flith.exe)
#  make test         compile et lance les tests unitaires
#  make integration  lance les tests d'intégration (bash + curl)
#  make DEBUG=1      compilation de débogage (+ sanitizers hors Windows)
#  make STATIC=1     exécutable statique (Docker, Alpine)
#  make HARDEN=0     sans les protections mémoire du compilateur (vieux compilateurs)
#  make TLS=1        ajoute HTTPS (module Rust tls/ basé sur rustls ; demande cargo)
#  make install      installe dans $(PREFIX)/bin (Linux/macOS)
#  make clean        supprime les fichiers générés
# ==============================================================================

CC       ?= gcc
ifeq ($(origin CC),default)
    CC = gcc
endif

PREFIX   ?= /usr/local
BIN_DIR   = bin
OBJ_DIR   = build

# CFLAGS / LDFLAGS restent libres pour l'utilisateur (make CFLAGS="-O3 -march=native").
CFLAGS   ?= -O2
LDFLAGS  ?=
FLITH_CFLAGS  = -std=c11 -Wall -Wextra -pthread -MMD -MP -Iinclude
FLITH_LDFLAGS =
LIBS      = -pthread

SRCS      = $(wildcard src/*.c)
OBJS      = $(patsubst src/%.c,$(OBJ_DIR)/%.o,$(SRCS))
LIB_OBJS  = $(filter-out $(OBJ_DIR)/main.o,$(OBJS))
DEPS      = $(OBJS:.o=.d)

ifeq ($(OS),Windows_NT)
    EXE       = .exe
    FLITH_CFLAGS += -D_WIN32_WINNT=0x0601 -D__USE_MINGW_ANSI_STDIO=1
    LIBS     += -lws2_32
    WINDRES  ?= windres
    RES_OBJ   = $(OBJ_DIR)/resources.res
else
    EXE       =
    FLITH_CFLAGS += -D_GNU_SOURCE
    RES_OBJ   =
endif

ifeq ($(DEBUG),1)
    FLITH_CFLAGS += -O0 -g
    ifneq ($(OS),Windows_NT)
        FLITH_CFLAGS  += -fsanitize=address,undefined -fno-omit-frame-pointer
        FLITH_LDFLAGS += -fsanitize=address,undefined
    endif
endif

# ---- Protections du compilateur et de l'éditeur de liens (actives par défaut) ----
# Canaris de pile, fonctions de la libc vérifiées, adresses aléatoires (PIE), GOT en lecture seule.
HARDEN ?= 1
STATIC_FLAG = -static
ifeq ($(HARDEN),1)
ifneq ($(DEBUG),1)
    FLITH_CFLAGS += -fstack-protector-strong
    ifneq ($(OS),Windows_NT)
        # _FORTIFY_SOURCE n'a d'effet (et ne compile sans avertissement) qu'avec optimisation.
        ifneq ($(filter-out -O0,$(filter -O%,$(CFLAGS))),)
            FLITH_CFLAGS += -U_FORTIFY_SOURCE -D_FORTIFY_SOURCE=2
        endif
        # macOS produit déjà des exécutables PIE et ne connaît pas -z.
        ifneq ($(shell uname -s),Darwin)
            FLITH_CFLAGS  += -fPIE
            FLITH_LDFLAGS += -Wl,-z,relro,-z,now
            STATIC_FLAG    = -static-pie
            ifneq ($(STATIC),1)
                FLITH_LDFLAGS += -pie
            endif
        endif
    else
        FLITH_LDFLAGS += -Wl,--dynamicbase,--nxcompat,--high-entropy-va
    endif
endif
endif

ifeq ($(STATIC),1)
    FLITH_LDFLAGS += $(STATIC_FLAG)
endif

# ---- HTTPS optionnel : bibliothèque statique Rust (tls/) liée au cœur C ----
# Sans TLS=1, rien de tout cela n'intervient : cœur 100 % C, aucune dépendance.
TLS ?= 0
ifeq ($(TLS),1)
    CARGO ?= cargo
    ifeq ($(OS),Windows_NT)
        # gcc/MinGW ne sait lier que la cible Rust GNU (ajoutée automatiquement si rustup est présent)
        RUST_TARGET  ?= x86_64-pc-windows-gnu
        TLS_SYS_LIBS ?= -lbcrypt -ladvapi32 -lkernel32 -lntdll -luserenv -lws2_32 -ldbghelp -lsynchronization
    else ifeq ($(shell uname -s),Darwin)
        TLS_SYS_LIBS ?= -framework CoreFoundation -framework Security -liconv -lc -lm
        TLS_STRIP     = -Wl,-dead_strip
    else
        TLS_SYS_LIBS ?= -ldl -lm -lrt
    endif
    # La bibliothèque standard Rust embarque ses symboles de débogage (~3,5 Mo) : on les retire.
    ifneq ($(DEBUG),1)
        TLS_STRIP    ?= -Wl,--gc-sections -s
        FLITH_LDFLAGS += $(TLS_STRIP)
    endif
    RUST_TARGET_DIR = tls/target/$(if $(RUST_TARGET),$(RUST_TARGET)/)release
    TLS_LIB      = $(RUST_TARGET_DIR)/libflith_tls.a
    OBJ_DIR      = build/tls
    FLITH_CFLAGS += -DFLITH_TLS=1 -Itls
    LIBS        := $(TLS_LIB) $(TLS_SYS_LIBS) $(LIBS)
else
    TLS_LIB      =
endif

# Changer d'options (TLS, DEBUG, STATIC, HARDEN) doit tout recompiler : on ne mélange pas les objets.
VARIANT_STAMP = build/.variant-tls$(TLS)-debug$(DEBUG)-static$(STATIC)-harden$(HARDEN)
$(shell mkdir -p build && [ -f $(VARIANT_STAMP) ] || { rm -f build/.variant-tls*; touch $(VARIANT_STAMP); })

TARGET      = $(BIN_DIR)/flith$(EXE)
TEST_TARGET = $(BIN_DIR)/unit_tests$(EXE)

.PHONY: all test integration fuzz install uninstall clean distclean

all: $(TARGET)

$(TARGET): $(OBJS) $(RES_OBJ) $(TLS_LIB) $(VARIANT_STAMP)
	@mkdir -p $(BIN_DIR)
	$(CC) $(CFLAGS) $(FLITH_CFLAGS) -o $@ $(OBJS) $(RES_OBJ) $(LDFLAGS) $(FLITH_LDFLAGS) $(LIBS)

$(OBJ_DIR)/%.o: src/%.c $(VARIANT_STAMP)
	@mkdir -p $(OBJ_DIR)
	$(CC) $(CFLAGS) $(FLITH_CFLAGS) -c $< -o $@

$(OBJ_DIR)/resources.res: resources.rc app_icon.ico
	@mkdir -p $(OBJ_DIR)
	$(WINDRES) $< -O coff -o $@

# Module HTTPS (Rust). --locked : versions figées par tls/Cargo.lock.
# Avec rustup, la version du compilateur est figée par tls/rust-toolchain.toml.
$(TLS_LIB): tls/Cargo.toml tls/Cargo.lock tls/rust-toolchain.toml tls/src/lib.rs
	$(if $(RUST_TARGET),@cd tls && if command -v rustup >/dev/null 2>&1; then rustup target add $(RUST_TARGET); fi)
	cd tls && $(CARGO) build --release --locked $(if $(RUST_TARGET),--target $(RUST_TARGET))
	@touch $@

$(OBJ_DIR)/unit_tests.o: tests/unit_tests.c $(VARIANT_STAMP)
	@mkdir -p $(OBJ_DIR)
	$(CC) $(CFLAGS) $(FLITH_CFLAGS) -c $< -o $@

$(TEST_TARGET): $(LIB_OBJS) $(OBJ_DIR)/unit_tests.o $(TLS_LIB) $(VARIANT_STAMP)
	@mkdir -p $(BIN_DIR)
	$(CC) $(CFLAGS) $(FLITH_CFLAGS) -o $@ $(LIB_OBJS) $(OBJ_DIR)/unit_tests.o $(LDFLAGS) $(FLITH_LDFLAGS) $(LIBS)

test: $(TEST_TARGET)
	./$(TEST_TARGET)

integration: $(TARGET)
	bash tests/integration.sh

# Fuzzing de l'analyseur HTTP (clang et libFuzzer). Durée en secondes : make fuzz FUZZ_TIME=600
# Une entrée qui échoue est gardée dans build/fuzz/ ; pour la rejouer : bin/fuzz_http <fichier>
FUZZ_CC   ?= clang
FUZZ_TIME ?= 30
fuzz:
	@mkdir -p $(BIN_DIR) build/fuzz/corpus
	$(FUZZ_CC) -std=c11 -Wall -Wextra -g -O1 -D_GNU_SOURCE -Iinclude \
		-fsanitize=fuzzer,address,undefined -fno-sanitize-recover=all \
		-o $(BIN_DIR)/fuzz_http tests/fuzz_http.c src/http_parser.c src/platform.c -pthread
	$(BIN_DIR)/fuzz_http -max_total_time=$(FUZZ_TIME) -max_len=4096 -timeout=5 -print_final_stats=1 \
		-dict=tests/fuzz_http.dict -artifact_prefix=build/fuzz/ build/fuzz/corpus

install: $(TARGET)
	install -d $(DESTDIR)$(PREFIX)/bin
	install -m 755 $(TARGET) $(DESTDIR)$(PREFIX)/bin/flith

uninstall:
	rm -f $(DESTDIR)$(PREFIX)/bin/flith

clean:
	rm -rf build $(BIN_DIR)

# Supprime aussi la compilation Rust du module HTTPS (longue à refaire).
distclean: clean
	rm -rf tls/target

-include $(DEPS) $(OBJ_DIR)/unit_tests.d
