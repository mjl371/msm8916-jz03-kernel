#!/usr/bin/env python3
"""Offline Android boot v0 repacker. Does NOT flash or access a block device."""
import argparse, gzip, hashlib, os, pathlib, stat, struct, sys, zlib

def read_regular(p):
    st=p.stat()
    if not stat.S_ISREG(st.st_mode):
        raise ValueError("Only regular files are accepted: "+str(p))
    return p.read_bytes()

def main():
    p=argparse.ArgumentParser(description=__doc__)
    p.add_argument("old_boot",type=pathlib.Path,help="CURRENT working Debian boot.img backup, not factory Android")
    p.add_argument("kernel",type=pathlib.Path,help="compiled Image.gz-dtb")
    p.add_argument("output",type=pathlib.Path,help="new output file, must not exist")
    g=p.add_mutually_exclusive_group()
    g.add_argument("--ramdisk",type=pathlib.Path,help="new initramfs built for the new kernel")
    g.add_argument("--no-ramdisk",action="store_true",help="direct root filesystem boot, only if root driver and filesystem are built in")
    p.add_argument("--max-size-mib",type=int,default=64)
    p.add_argument("--inspect",action="store_true",help="report template metadata without writing output")
    a=p.parse_args()
    o=read_regular(a.old_boot)
    if len(o)<1632 or o[:8]!=b"ANDROID!": raise ValueError("Not an Android boot header; stop")
    k,ka,r,ra,s,sa,ta,pg,hv,osver=struct.unpack_from("<10I",o,8)
    print(f"old kernel={k}, ramdisk={r}, second={s}, page={pg}, header_version/legacy_dt_size={hv}")
    print(f"kernel_addr=0x{ka:08x}, ramdisk_addr=0x{ra:08x}, tags_addr=0x{ta:08x}")
    cmd=(o[64:576].split(b"\0",1)[0]+o[608:1632].split(b"\0",1)[0]).decode("ascii",errors="replace")
    print("cmdline:",cmd)
    if a.inspect: return
    if hv!=0 or s!=0 or pg not in (2048,4096,8192,16384) or not k:
        raise ValueError("Unsupported boot format, legacy separate DT, second stage, or version; no image written")
    align=lambda n: (n+pg-1)//pg*pg
    end=pg+align(k)+align(r)+align(s)
    if len(o)<end or any(o[end:]): raise ValueError("Unexpected trailing/signature data; manual unpack required")
    old_kernel=o[pg:pg+k]
    def appended_dtb(data):
        if data[:2]!=b"\x1f\x8b": raise ValueError("Expected gzip-compressed kernel with appended DTB")
        d=zlib.decompressobj(16+zlib.MAX_WBITS)
        # Decompress for format validation; input is a trusted local build/template.
        d.decompress(data)
        tail=d.unused_data
        if not d.eof or tail[:4]!=b"\xd0\x0d\xfe\xed":
            raise ValueError("No direct appended FDT found; template format not yet supported")
        total=struct.unpack_from(">I",tail,4)[0]
        if total<40 or total!=len(tail): raise ValueError("Multiple / padded / malformed DTBs need manual review")
        return tail
    appended_dtb(old_kernel)
    new=read_regular(a.kernel)
    appended_dtb(new)
    if a.ramdisk: ram=read_regular(a.ramdisk)
    elif r and not a.no_ramdisk: raise ValueError("Old initramfs may contain incompatible modules; provide matching --ramdisk or explicit --no-ramdisk")
    else: ram=b""
    if not ram and "root=" not in cmd: raise ValueError("No direct root= argument found; cannot safely pack without a ramdisk")
    h=bytearray(o[:pg])
    struct.pack_into("<I",h,8,len(new))
    struct.pack_into("<I",h,16,len(ram))
    digest=hashlib.sha1()
    for b in (new,ram,b""):
        digest.update(b); digest.update(struct.pack("<I",len(b)))
    h[576:608]=digest.digest().ljust(32,b"\0")
    image=bytes(h)+new.ljust(align(len(new)),b"\0")+ram.ljust(align(len(ram)),b"\0")
    if not 1<=a.max_size_mib<=128 or len(image)>a.max_size_mib*1024*1024:
        raise ValueError("Output exceeds configured boot partition size limit")
    with a.output.open("xb") as f: f.write(image)
    print(f"Created {a.output}: {len(image)} bytes; UNSIGNED experimental image. Never auto-flashed.")
if __name__=="__main__":
    try: main()
    except (OSError,ValueError,struct.error,zlib.error) as e:
        print("ERROR:",e,file=sys.stderr); sys.exit(2)
