#!/usr/bin/env python3
"""Make an ARM ELF shared library loadable by glibc < 2.35 with BIND_NOW.

Old glibc (the Kindle has 2.20) relocates a BIND_NOW object by processing
[DT_REL, DT_REL + DT_RELSZ + DT_PLTRELSZ) as one range: it assumes .rel.plt
directly follows .rel.dyn. LLD places .ARM.exidx between them, so the loader
reads unwind entries as relocations (they decode as R_ARM_PC24) and writes
into read-only .rodata: an instant SIGSEGV.

This swaps the two blocks in place: .rel.plt moves to directly after .rel.dyn
and .ARM.exidx moves after it, into the same bytes. Then it:
  - re-targets every exidx PREL31 field (they are relative to their own
    address) to keep pointing at the same functions and .ARM.extab entries;
  - updates DT_JMPREL, the PT_ARM_EXIDX program header and both section headers.
Nothing else refers to these addresses: the unwinder finds the table through
PT_ARM_EXIDX via dl_iterate_phdr. The script checks for exactly this layout
and refuses anything else.

usage: fix_rel_layout.py IN OUT
"""
import struct
import sys

PT_LOAD, PT_ARM_EXIDX = 1, 0x70000001
DT_NULL, DT_REL, DT_RELSZ, DT_JMPREL, DT_PLTRELSZ = 0, 17, 18, 23, 2


def die(msg):
    sys.exit(f"fix_rel_layout: {msg}")


def main(src, dst):
    d = bytearray(open(src, "rb").read())
    if d[:4] != b"\x7fELF" or d[4] != 1 or d[5] != 1 or struct.unpack_from("<H", d, 18)[0] != 40:
        die("not a 32-bit little-endian ARM ELF")
    e_phoff, e_shoff = struct.unpack_from("<II", d, 28)
    e_phentsize, e_phnum, e_shentsize, e_shnum, e_shstrndx = struct.unpack_from("<HHHHH", d, 42)

    phdrs = []
    for i in range(e_phnum):
        off = e_phoff + i * e_phentsize
        phdrs.append((off, struct.unpack_from("<8I", d, off)))

    def v2o(v):
        for _, (t, o, va, _pa, fsz, _m, _f, _a) in phdrs:
            if t == PT_LOAD and va <= v < va + fsz:
                return o + v - va
        die(f"address {v:#x} is not file-backed")

    dyn = next((p for p in phdrs if p[1][0] == 2), None)  # PT_DYNAMIC
    if not dyn:
        die("no PT_DYNAMIC")
    tags, i = {}, 0
    while True:
        off = dyn[1][1] + 8 * i
        tag, val = struct.unpack_from("<iI", d, off)
        if tag == DT_NULL:
            break
        tags[tag] = (off, val)
        i += 1
    if not all(t in tags for t in (DT_REL, DT_RELSZ, DT_JMPREL, DT_PLTRELSZ)):
        die("missing REL/JMPREL dynamic tags")
    rel, relsz = tags[DT_REL][1], tags[DT_RELSZ][1]
    jmprel, pltrelsz = tags[DT_JMPREL][1], tags[DT_PLTRELSZ][1]
    if rel + relsz == jmprel:
        print("fix_rel_layout: already contiguous, copying unchanged")
        open(dst, "wb").write(d)
        return

    exidx = next((p for p in phdrs if p[1][0] == PT_ARM_EXIDX), None)
    if not exidx:
        die("relocations not contiguous and no PT_ARM_EXIDX between them")
    ex_off, (_, ex_o, ex_va, _, ex_sz, ex_msz, _, _) = exidx
    if not (ex_va == rel + relsz and ex_va + ex_sz == jmprel and ex_sz == ex_msz):
        die(f"unexpected layout: rel end {rel + relsz:#x}, exidx {ex_va:#x}+{ex_sz:#x}, jmprel {jmprel:#x}")
    # Same file<->vaddr delta for the whole span (one R segment).
    base = v2o(rel + relsz)
    if v2o(jmprel) - base != jmprel - (rel + relsz):
        die("span is not in one segment")

    old_ex = bytes(d[base: base + ex_sz])
    plt = bytes(d[base + ex_sz: base + ex_sz + pltrelsz])
    new_jmprel = rel + relsz
    new_ex_va = new_jmprel + pltrelsz
    delta = new_ex_va - ex_va

    def prel31(word, place_old, place_new):
        target = (place_old + ((word & 0x7FFFFFFF) ^ 0x40000000) - 0x40000000) & 0xFFFFFFFF
        rel_new = (target - place_new) & 0xFFFFFFFF
        if not (-(1 << 30) <= ((rel_new ^ 0x80000000) - 0x80000000) < (1 << 30)):
            die("PREL31 out of range after move")
        return (word & 0x80000000) | (rel_new & 0x7FFFFFFF)

    new_ex = bytearray(old_ex)
    for k in range(0, ex_sz, 8):
        w0, w1 = struct.unpack_from("<II", old_ex, k)
        a = ex_va + k
        w0 = prel31(w0, a, a + delta)
        if w1 != 1 and not (w1 & 0x80000000):  # not CANTUNWIND, not inline
            w1 = prel31(w1, a + 4, a + 4 + delta)
        struct.pack_into("<II", new_ex, k, w0, w1)

    d[base: base + pltrelsz] = plt
    d[base + pltrelsz: base + pltrelsz + ex_sz] = new_ex
    struct.pack_into("<iI", d, tags[DT_JMPREL][0], DT_JMPREL, new_jmprel)
    struct.pack_into("<III", d, ex_off + 4, ex_o + delta, ex_va + delta, ex_va + delta)

    # Section headers (for tools; the loader doesn't read them).
    shstr_off = struct.unpack_from("<10I", d, e_shoff + e_shstrndx * e_shentsize)[4]
    for i in range(e_shnum):
        off = e_shoff + i * e_shentsize
        sh = list(struct.unpack_from("<10I", d, off))
        name = bytes(d[shstr_off + sh[0]:]).split(b"\0", 1)[0]
        if name == b".rel.plt":
            sh[3], sh[4] = new_jmprel, v2o(new_jmprel)
        elif name == b".ARM.exidx":
            sh[3], sh[4] = new_ex_va, v2o(new_ex_va)
        else:
            continue
        struct.pack_into("<10I", d, off, *sh)

    open(dst, "wb").write(d)
    print(f"fix_rel_layout: moved .rel.plt to {new_jmprel:#x}, .ARM.exidx to {new_ex_va:#x} "
          f"({ex_sz // 8} entries re-targeted)")


if __name__ == "__main__":
    if len(sys.argv) != 3:
        die(__doc__)
    main(sys.argv[1], sys.argv[2])
