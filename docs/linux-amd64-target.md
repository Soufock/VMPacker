# Linux amd64 ELF 保护方案

**状态** 待实现

目标是让 VMPacker 能选择 Linux amd64（x86-64）ELF 中的函数，将它们翻译为 VM 字节码，并让保护后的 ELF 在 Linux amd64 上运行。

## 现状

| 场景 | 已验证结果 |
| --- | --- |
| 在 Linux amd64 上运行 CLI | CI 已配置该平台的 CLI 构建。Linux amd64 容器中的 CLI 成功保护了一个 ARM64 C 样例。在 Linux ARM64 容器中运行原始和保护后的 ELF，退出码均为 `37`。 |
| 查看 amd64 ELF 信息 | `vmpacker -info` 返回架构 `EM_X86_64`。 |
| 保护 amd64 ELF | CLI 返回 `ARM64 only, got: EM_X86_64`。GUI 的 ELF 分析也只接收 ARM64。 |

[CI 构建矩阵](../.github/workflows/build.yml) · [ELF 打包入口](../pkg/binary/elf/packer.go) · [GUI ELF 分析](../vmp-gui/backend/api/engine.go)

## 首版范围

使用带函数符号、具备可用 `PT_NOTE` 的小端 ELF64 `ET_EXEC` 样例。保护对象选用 GCC 或 Clang 编译的 System V ABI C 整数叶子函数，覆盖整数参数和返回值、基本算术、指针读写及函数内条件分支。首版以 CLI 的 `-func` 路径验收。

PIE、外部调用、浮点与 SIMD、Go 内部 ABI 和 GUI 入口列入后续验证。Go 对照样例曾因 ARM64 函数符号范围包含尾部填充而被拒绝，后续需要独立验证 Go ELF 的函数边界和调用约定。

## 实现路径

1. **按 ELF 架构选择后端。** 根据 `e_machine` 选择解码器、翻译器、VM stub 和入口跳板。ELF 符号查找、函数代码提取和字节码封装可以复用。CLI 与 GUI 共享目标架构校验后，GUI 可接入同一保护链路。 [打包入口](../pkg/binary/elf/packer.go)
2. **支持 x86-64 指令语义。** 当前解码接口接收固定 32 位字。amd64 后端可以用 `x86asm` 解码字节流，记录每条指令的长度、操作数和函数内偏移。翻译层需要处理部分寄存器写入、操作数宽度、`RFLAGS` 和相对寻址，并校验分支落在有效指令边界。 [当前解码接口](../pkg/vm/types.go) · [x86asm](https://pkg.go.dev/golang.org/x/arch/x86/x86asm)
3. **新增 amd64 VM stub 和跳板。** 复用 VM 的通用算术、内存和字节码处理逻辑，按 System V ABI 处理参数、返回值、寄存器保存和栈对齐。结合 ELF 布局验证 stub 的位置无关性和入口可覆盖长度。amd64 探测样例中的 `compute` 只有 9 字节，可用来验证跳板长度检查，按新跳板实际所需空间决定接受或报错。 [现有 ARM64 stub](../stub/linux/arm64/vm_interp.c) · [现有跳板](../pkg/binary/elf/trampoline.go) · [x86-64 System V ABI](https://gitlab.com/x86-psABIs/x86-64-ABI/-/blob/master/x86-64-ABI/low-level-sys-info.tex)
4. **验证 ELF 装载。** 利用现有 ELF 段布局逻辑，核对段对齐和输入样例的 `PT_NOTE` 是否可用。全部校验与翻译通过后再写出 ELF。 [段布局](../pkg/binary/elf/packer.go)

## 验收

- 在 Linux amd64 上编译并运行 C 样例，使用 CLI 保护选定函数，对比普通值、零值和边界值下的输出及退出码。
- 覆盖整数返回、条件跳转的跳转和未跳转路径、指针读写。通过测试构建的入口跟踪确认保护后的函数进入 amd64 VM stub。
- 对入口过短、缺少可用 `PT_NOTE`、分支目标无效或含未支持指令的样例，检查非零退出码和具体的错误原因。
- 运行现有 Go 单元测试，并再次保护和运行 ARM64 C 样例，确认两个架构的选择及产物相互独立。
