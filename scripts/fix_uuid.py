"""Gives every slice of a Mach-O binary a fixed LC_UUID.

macOS ties the "Local Network" permission to the UUID of the main executable.
The linker makes a new one for every build, so after each update the switch in
System Settings looked on but did nothing until toggled. A UUID that never
changes keeps the permission across updates.

Usage: fix_uuid.py <binary> <name>
"""
import struct, sys, uuid

LC_UUID = 0x1B
FAT_MAGIC, FAT_MAGIC_64 = 0xCAFEBABE, 0xCAFEBABF
MH_MAGIC_64, MH_MAGIC = 0xFEEDFACF, 0xFEEDFACE

def patch_slice(data, off, name):
    magic = struct.unpack_from("<I", data, off)[0]
    if magic not in (MH_MAGIC_64, MH_MAGIC):
        raise SystemExit(f"not a little-endian Mach-O slice at {off:#x}")
    cputype, _, _, ncmds, _, _ = struct.unpack_from("<iiIIII", data, off + 4)
    p = off + (32 if magic == MH_MAGIC_64 else 28)
    for _ in range(ncmds):
        cmd, size = struct.unpack_from("<II", data, p)
        if cmd == LC_UUID:
            new = uuid.uuid5(uuid.NAMESPACE_URL, f"{name}/{cputype}").bytes
            data[p + 8:p + 24] = new
            print(f"cputype {cputype}: LC_UUID -> {uuid.UUID(bytes=new)}")
            return
        p += size
    raise SystemExit("no LC_UUID found")

path, name = sys.argv[1], sys.argv[2]
data = bytearray(open(path, "rb").read())
magic = struct.unpack_from(">I", data, 0)[0]
if magic in (FAT_MAGIC, FAT_MAGIC_64):
    n = struct.unpack_from(">I", data, 4)[0]
    for i in range(n):
        if magic == FAT_MAGIC:
            _, _, offset, _, _ = struct.unpack_from(">iiIII", data, 8 + i * 20)
        else:
            _, _, offset, _, _, _ = struct.unpack_from(">iiQQII", data, 8 + i * 32)
        patch_slice(data, offset, name)
else:
    patch_slice(data, 0, name)
open(path, "wb").write(data)
