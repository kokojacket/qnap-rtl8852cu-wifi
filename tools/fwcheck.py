#!/usr/bin/env python
# fwcheck.py - compare a new QTS firmware's kernel with the one 8852cu.ko was built for, offline.
# https://github.com/kokojacket/qnap-rtl8852cu-wifi   (README.md: offline check of a new firmware)
#
# Runs with Python 2.7 (the NAS has /usr/local/bin/python) or Python 3, no extra packages.
#
#   vmlinux BZIMAGE OUT          unpack the kernel ELF (vmlinux) from a bzImage
#   builtin OLD.ko VMLINUX       find every function of an old module in a new kernel, byte for byte
#                                (bytes the linker fills in are skipped). Use it when a module became
#                                built-in: if the code is the same, so are the struct offsets in it.
#   exports VMLINUX MOD.ko [KO...]
#                                list symbols MOD.ko needs that neither the kernel nor the given
#                                modules export (empty = all there)
#   moddiff OLD_DIR NEW_DIR      sort the .ko files of two module directories into: identical,
#                                local-names (only GCC's numbered local symbols differ, same code),
#                                other bytes, size changed
from __future__ import print_function
import os
import re
import struct
import sys
import zlib


class Elf(object):
    def __init__(self, path):
        with open(path, 'rb') as f:
            self.data = d = f.read()
        if d[:4] != b'\x7fELF' or bytearray(d[4:5])[0] != 2:
            sys.exit('%s: not a 64-bit ELF file' % path)
        shoff = struct.unpack_from('<Q', d, 0x28)[0]
        shentsize, shnum, shstrndx = struct.unpack_from('<HHH', d, 0x3a)
        self.sections = []
        for i in range(shnum):
            f = struct.unpack_from('<IIQQQQIIQQ', d, shoff + i * shentsize)
            self.sections.append(dict(idx=i, name_off=f[0], type=f[1], flags=f[2], addr=f[3],
                                      off=f[4], size=f[5], link=f[6], info=f[7]))
        names = self.sections[shstrndx]
        for s in self.sections:
            s['name'] = self.cstr(names['off'] + s['name_off'])

    def cstr(self, off):
        return self.data[off:self.data.index(b'\0', off)].decode('latin1')

    def section(self, name):
        for s in self.sections:
            if s['name'] == name:
                return s
        return None

    def content(self, s):
        return b'' if s['type'] == 8 else self.data[s['off']:s['off'] + s['size']]   # 8 = NOBITS

    def symbols(self):
        out = []
        for s in self.sections:
            if s['type'] != 2:   # SYMTAB
                continue
            strtab = self.sections[s['link']]
            for i in range(s['size'] // 24):
                name, info, other, shndx, value, size = struct.unpack_from('<IBBHQQ', self.data, s['off'] + i * 24)
                out.append(dict(name=self.cstr(strtab['off'] + name), type=info & 0xf, bind=info >> 4,
                                shndx=shndx, value=value, size=size))
        return out

    def reloc_mask(self, target):
        """bytearray over section `target`: 1 where a relocation writes (x86-64)."""
        width = {1: 8, 24: 8}   # R_X86_64_64, R_X86_64_PC64; the others used in modules write 4 bytes
        m = bytearray(target['size'])
        for s in self.sections:
            if s['type'] == 4 and s['info'] == target['idx']:   # RELA for this section
                for i in range(s['size'] // 24):
                    off, info = struct.unpack_from('<QQ', self.data, s['off'] + i * 24)
                    for k in range(width.get(info & 0xffffffff, 4)):
                        if off + k < len(m):
                            m[off + k] = 1
        return m


def cmd_vmlinux(bzimage, out):
    with open(bzimage, 'rb') as f:
        data = f.read()
    pos = data.find(b'\x1f\x8b\x08')
    while pos != -1:
        try:
            v = zlib.decompressobj(16 + zlib.MAX_WBITS).decompress(data[pos:])
        except zlib.error:
            v = b''
        if v[:4] == b'\x7fELF':
            with open(out, 'wb') as f:
                f.write(v)
            print('vmlinux: gzip payload at offset %d, %d bytes -> %s' % (pos, len(v), out))
            return 0
        pos = data.find(b'\x1f\x8b\x08', pos + 1)
    print('no gzip-compressed vmlinux found (QNAP used gzip so far; other compressions are not handled)')
    return 1


def cmd_builtin(ko, vmlinux, min_size=24):
    mod, vm = Elf(ko), Elf(vmlinux)
    hay = b''.join(vm.content(s) for s in vm.sections if s['type'] == 1 and s['flags'] & 0x4)  # code
    masks = {}
    found, missing, small = 0, [], 0
    for f in mod.symbols():
        if f['type'] != 2 or f['size'] == 0:   # FUNC
            continue
        if f['size'] < min_size:
            small += 1
            continue
        sec = mod.sections[f['shndx']]
        if sec['idx'] not in masks:
            masks[sec['idx']] = mod.reloc_mask(sec)
        code = mod.content(sec)[f['value']:f['value'] + f['size']]
        mask = masks[sec['idx']][f['value']:f['value'] + f['size']]
        for k in range(min(5, len(mask))):   # call __fentry__ (ftrace), may be patched
            mask[k] = 1
        if match(hay, code, mask):
            found += 1
        else:
            missing.append((f['size'], f['name']))
    total = found + len(missing)
    print('%s: %d of %d functions (>= %d bytes) found byte-identical in %s; %d smaller ones skipped'
          % (os.path.basename(ko), found, total, min_size, os.path.basename(vmlinux), small))
    for size, name in sorted(missing, reverse=True):
        print('  not found: %s (%d bytes)' % (name, size))
    return 0


def match(hay, code, mask):
    # anchor on the longest run of fixed bytes, then compare the rest
    best, start, run = (0, 0), 0, 0
    for i, m in enumerate(bytearray(mask)):
        if m:
            run = 0
            continue
        if run == 0:
            start = i
        run += 1
        if run > best[0]:
            best = (run, start)
    n, a = best
    if n >= 8:
        anchor = code[a:a + n]
        pos = hay.find(anchor)
        while pos != -1:
            base = pos - a
            if base >= 0 and same(hay[base:base + len(code)], code, mask):
                return True
            pos = hay.find(anchor, pos + 1)
        return False
    pat = b''.join(b'.' if mask[i] else re.escape(code[i:i + 1]) for i in range(len(code)))
    return re.search(pat, hay, re.DOTALL) is not None


def same(cand, code, mask):
    if len(cand) != len(code):
        return False
    c, o = bytearray(cand), bytearray(code)
    return all(mask[i] or c[i] == o[i] for i in range(len(o)))


def kernel_exports(vmlinux):
    """names in __ksymtab/__ksymtab_gpl (5.10 x86-64: entries of three s32 offsets, PREL32)."""
    vm = Elf(vmlinux)
    strs = vm.section('__ksymtab_strings')
    sdata = vm.content(strs)
    names = set()
    for secname in ('__ksymtab', '__ksymtab_gpl'):
        s = vm.section(secname)
        if s is None:
            continue
        d = vm.content(s)
        for i in range(len(d) // 12):
            name_off = struct.unpack_from('<i', d, i * 12 + 4)[0]
            off = s['addr'] + i * 12 + 4 + name_off - strs['addr']
            names.add(sdata[off:sdata.index(b'\0', off)].decode('latin1'))
    return names


def cmd_exports(vmlinux, ko, others):
    have = kernel_exports(vmlinux)
    print('%s exports %d symbols' % (os.path.basename(vmlinux), len(have)))
    for o in others:
        have.update(s['name'][len('__ksymtab_'):] for s in Elf(o).symbols()
                    if s['name'].startswith('__ksymtab_'))
    need = sorted(set(s['name'] for s in Elf(ko).symbols()
                      if s['shndx'] == 0 and s['name'] and s['bind'] in (1, 2)))
    missing = [n for n in need if n not in have]
    print('%s needs %d symbols, %d not exported' % (os.path.basename(ko), len(need), len(missing)))
    for n in missing:
        print('  missing: ' + n)
    return 1 if missing else 0


def ko_files(root):
    out = {}
    for dp, dn, fn in os.walk(root, followlinks=True):
        for f in fn:
            if f.endswith('.ko'):
                out[os.path.relpath(os.path.join(dp, f), root)] = os.path.join(dp, f)
    return out


def only_digits_differ(a, b):
    """same length; every differing byte is an ASCII digit on both sides (e.g. __msg.55367 vs .55374)"""
    for off in range(0, len(a), 4096):
        if a[off:off + 4096] == b[off:off + 4096]:
            continue
        x, y = bytearray(a[off:off + 4096]), bytearray(b[off:off + 4096])
        for i in range(len(x)):
            if x[i] != y[i] and not (48 <= x[i] <= 57 and 48 <= y[i] <= 57):
                return False
    return True


def cmd_moddiff(old_dir, new_dir):
    old, new = ko_files(old_dir), ko_files(new_dir)
    groups = dict(identical=[], local_names=[], other_bytes=[], size_changed=[])
    for rel in sorted(set(old) & set(new)):
        with open(old[rel], 'rb') as f:
            a = f.read()
        with open(new[rel], 'rb') as f:
            b = f.read()
        if a == b:
            groups['identical'].append(rel)
        elif len(a) != len(b):
            groups['size_changed'].append(rel)
        else:
            groups['local_names' if only_digits_differ(a, b) else 'other_bytes'].append(rel)
    print('%d .ko files in both (%d only old, %d only new)'
          % (len(set(old) & set(new)), len(set(old) - set(new)), len(set(new) - set(old))))
    for g in ('identical', 'local_names', 'other_bytes', 'size_changed'):
        print('%-13s %4d  %s' % (g, len(groups[g]), ' '.join(groups[g]) if g != 'identical' else ''))
    return 0


def main(argv):
    cmds = {'vmlinux': (cmd_vmlinux, 2, 2), 'builtin': (cmd_builtin, 2, 2),
            'exports': (lambda v, k, *o: cmd_exports(v, k, o), 2, 99), 'moddiff': (cmd_moddiff, 2, 2)}
    if len(argv) < 2 or argv[1] not in cmds or not cmds[argv[1]][1] <= len(argv) - 2 <= cmds[argv[1]][2]:
        with open(argv[0]) as f:
            for line in f.readlines()[1:]:
                if not line.startswith('#'):
                    break
                print(line[2:].rstrip())
        return 2
    return cmds[argv[1]][0](*argv[2:])


if __name__ == '__main__':
    sys.exit(main(sys.argv))
