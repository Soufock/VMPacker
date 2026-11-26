# ============================================================
# VMP 工具链 Makefile
# make all    → 编译 C stub → 嵌入 Go → 输出到 build/
# make stub   → 仅编译 VM 解释器 blob
# make packer → 编译 Go packer（自动生成并嵌入 stub）
# make demo   → 交叉编译 demo 程序
# make test   → 运行 Go 单元测试
# make clean  → 清理所有产物
# ============================================================

# Windows 使用原生目录和文件命令，macOS 和 Linux 使用 POSIX 命令。
ifeq ($(OS),Windows_NT)
PACKER_EXT = .exe
MAKE_DIR   = powershell -NoProfile -Command "New-Item -ItemType Directory -Force -Path '$@' | Out-Null"
COPY_FILE  = copy /Y "$(subst /,\,$<)" "$(subst /,\,$@)" > nul
else
MAKE_DIR   = mkdir -p "$@"
COPY_FILE  = cp "$<" "$@"
ifeq ($(shell uname -s),Darwin)
CROSS   ?= aarch64-elf-
endif
endif

# 交叉编译工具链：stub 无需 Linux libc。
CROSS   ?= aarch64-linux-gnu-
CC       = $(CROSS)gcc
LD       = $(CROSS)ld
OBJCOPY  = $(CROSS)objcopy
GO       = go

# 交叉编译器仅供 C 目标使用，Go 和 Wails 自行选择宿主编译器。
unexport CC

# 目录
STUB_DIR   = stub/linux/arm64
CMD_DIR    = cmd/vmpacker
DEMO_DIR   = demo
BUILD_DIR  = build
GUI_DIR    = vmp-gui

# ------ VM 解释器 blob ------
STUB_SRC   = $(STUB_DIR)/vm_interp.c
STUB_HEADERS = $(wildcard $(STUB_DIR)/*.h $(STUB_DIR)/vm_handlers/*.h)
STUB_LDS   = $(STUB_DIR)/vm_interp.lds
STUB_O     = $(BUILD_DIR)/stub/vm_interp.o
STUB_ELF   = $(BUILD_DIR)/stub/vm_interp.elf
STUB_RAW   = $(BUILD_DIR)/vm_interp_raw.bin
STUB_BIN   = $(BUILD_DIR)/vm_interp.bin
CLI_STUB   = $(CMD_DIR)/vm_interp.bin
GUI_STUB   = $(GUI_DIR)/backend/api/vm_interp.bin

# ------ Go packer ------
PACKER     = $(BUILD_DIR)/vmpacker$(PACKER_EXT)

# ------ Demo ------
DEMO_LICENSE     = $(BUILD_DIR)/demo_license
DEMO_SIMPLE      = $(BUILD_DIR)/demo_simple

# 编译选项 (必须 -mcmodel=tiny，禁止 -fPIC)
STUB_CFLAGS = -c -Os -mcmodel=tiny -fno-stack-protector \
              -fno-builtin -nostdlib -march=armv8-a \
              -DVM_INDIRECT_DISPATCH -DVM_FUNC_SPLIT -DVM_TOKEN_ENTRY

DEMO_CFLAGS = -static -O0 -march=armv8-a

# ============================================================
.PHONY: all stub packer demo test clean help gui sync-public
.DELETE_ON_ERROR:

all: stub packer
	@echo ""
	@echo "[+] Build complete: $(BUILD_DIR)/"

# ------ VM 解释器 blob ------
stub: $(CLI_STUB)

$(STUB_O): $(STUB_SRC) $(STUB_HEADERS) | $(BUILD_DIR)/stub
	$(CC) $(STUB_CFLAGS) $< -o $@

$(STUB_ELF): $(STUB_O) $(STUB_LDS)
	$(LD) -T $(STUB_LDS) -o $@ $(STUB_O)

$(STUB_RAW): $(STUB_ELF)
	$(OBJCOPY) -O binary $< $@

$(STUB_BIN): $(STUB_ELF) $(STUB_RAW) internal/stubblob/main.go
ifeq ($(OS),Windows_NT)
	@powershell -NoProfile -Command "$$env:GOOS = & '$(GO)' env GOHOSTOS; $$env:GOARCH = & '$(GO)' env GOHOSTARCH; & '$(GO)' run ./internal/stubblob '$<' '$(STUB_RAW)' '$@'; exit $$LASTEXITCODE"
else
	GOOS=$(shell $(GO) env GOHOSTOS) GOARCH=$(shell $(GO) env GOHOSTARCH) $(GO) run ./internal/stubblob "$<" "$(STUB_RAW)" "$@"
endif

$(CLI_STUB) $(GUI_STUB): $(STUB_BIN)
	@$(COPY_FILE)

# ------ Go packer (embed vm_interp.bin) ------
packer: $(CLI_STUB) | $(BUILD_DIR)
ifeq ($(OS),Windows_NT)
	@powershell -Command "if (Test-Path '$(PACKER)') { Remove-Item -Force '$(PACKER)' -ErrorAction SilentlyContinue }"
endif
	$(GO) build -o $(PACKER) ./$(CMD_DIR)/
	@echo "[+] packer: $(PACKER)"

# ------ Demo 程序 ------
demo: $(DEMO_LICENSE) $(DEMO_SIMPLE)

$(DEMO_LICENSE): $(DEMO_DIR)/demo_license.c | $(BUILD_DIR)
	$(CC) $(DEMO_CFLAGS) $< -o $@
	@echo "[+] demo: $@"

$(DEMO_SIMPLE): $(DEMO_DIR)/demo_simple.c | $(BUILD_DIR)
	$(CC) -static -O1 -nostdlib -march=armv8-a $< -o $@
	@echo "[+] demo: $@"

# ------ 测试 ------
test: $(CLI_STUB)
	$(GO) test ./...

# ------ 目录创建 ------
$(BUILD_DIR):
	@$(MAKE_DIR)

$(BUILD_DIR)/stub: | $(BUILD_DIR)
	@$(MAKE_DIR)

# ------ 清理 ------
clean:
ifeq ($(OS),Windows_NT)
	@powershell -Command "Remove-Item -Recurse -Force -ErrorAction SilentlyContinue '$(BUILD_DIR)', '$(CLI_STUB)', '$(GUI_STUB)'"
else
	@rm -rf "$(BUILD_DIR)" "$(CLI_STUB)" "$(GUI_STUB)"
endif
	@echo "[+] cleaned"

# ------ 帮助 ------
help:
	@echo "make all     - 编译 stub + packer (输出到 build/)"
	@echo "make stub    - 仅编译 VM 解释器 blob"
	@echo "make packer  - 编译 Go packer (自动嵌入 blob)"
	@echo "make gui     - 编译当前平台的 Wails GUI（Windows 上生成 NSIS 安装包）"
	@echo "make demo    - 交叉编译 demo 程序（需要带 Linux libc 的 ARM64 工具链）"
	@echo "make test    - 运行单元测试"
	@echo "make clean        - 清理所有产物"
	@echo "make sync-public  - 同步到公开仓库 (vmpack remote)"

# ------ GUI 版本 (Wails) ------
gui: stub $(GUI_STUB)
ifeq ($(OS),Windows_NT)
	@powershell -Command "$$env:PATH = 'C:\Program Files (x86)\NSIS;' + $$env:PATH; cd '$(GUI_DIR)'; wails build -nsis"
else
	cd "$(GUI_DIR)" && wails build
endif
	@echo "[+] GUI: $(GUI_DIR)/build/bin/"

# ------ 同步公开仓库 ------
sync-public:
	@powershell -ExecutionPolicy Bypass -File sync-public.ps1

