package main

import (
	"debug/elf"
	"encoding/binary"
	"fmt"
	"os"
)

func main() {
	if len(os.Args) != 4 {
		fmt.Fprintln(os.Stderr, "usage: stubblob <stub.elf> <stub-raw.bin> <output.bin>")
		os.Exit(2)
	}
	if err := writeBlob(os.Args[1], os.Args[2], os.Args[3]); err != nil {
		fmt.Fprintln(os.Stderr, err)
		os.Exit(1)
	}
}

func writeBlob(elfPath, rawPath, outputPath string) error {
	stub, err := elf.Open(elfPath)
	if err != nil {
		return err
	}
	defer stub.Close()

	symbols, err := stub.Symbols()
	if err != nil {
		return fmt.Errorf("read symbols from %s: %w", elfPath, err)
	}
	offsets := make(map[string]uint64, len(symbols))
	for _, symbol := range symbols {
		if symbol.Section != elf.SHN_UNDEF {
			offsets[symbol.Name] = symbol.Value
		}
	}

	raw, err := os.ReadFile(rawPath)
	if err != nil {
		return err
	}
	// The linker script starts the stub at address zero, so symbol values
	// are byte offsets into the raw stub.
	entries := [...]string{"vm_entry", "vm_entry_token", "_token_table_va"}
	blob := make([]byte, 0, len(entries)*8+len(raw))
	for _, name := range entries {
		offset, ok := offsets[name]
		if !ok {
			return fmt.Errorf("symbol %s not found in %s", name, elfPath)
		}
		if offset >= uint64(len(raw)) {
			return fmt.Errorf("symbol %s at %#x is outside %s", name, offset, rawPath)
		}
		blob = binary.LittleEndian.AppendUint64(blob, offset)
	}
	blob = append(blob, raw...)
	if err := os.WriteFile(outputPath, blob, 0o644); err != nil {
		return err
	}
	fmt.Printf("[+] %s: %d bytes\n", outputPath, len(blob))
	return nil
}
