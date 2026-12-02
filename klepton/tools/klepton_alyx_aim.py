"""Prepare the exact supported Alyx guest with signed, fallback-safe aim stubs.
Only a new output is written; code/data fingerprints and byte parity are checked.
"""
from pathlib import Path
import argparse,hashlib,json,os,struct,subprocess,tempfile
import klepton_ldwrap as wrap

ELF_SHA="c2e2cb26ade92b81fa74d4f3872ff74ab89e1b6b40a450a5d5362badc3ba3ce8"
TEXT_SHA="13bc16a4ebb411df6561ef095571e926bd1924c5cc8f0bdc958c739057e8ac08"
DATA_SHA="2e285f330f46bb4eb5a5131fae749c3b65a6aa6ee9fc1916fdfa11b0d7595850"
BASE=0x1c000

def require(ok,why):
    if not ok:raise ValueError(why)

def qualify(data):
    # Accept only the reviewed unsigned linker output or its re-signed form.
    # The three normalized fields are signature allocation sizes, not code,
    # symbol tables, function starts, image identity or branch targets.
    prefix=0x27f6af0
    require(prefix<=len(data)<prefix+32*1024*1024,"Unrecognized prepared file size")
    normalized=bytearray(data[:prefix])
    for at,n in [(848,8),(864,8),(1284,4)]:normalized[at:at+n]=bytes(n)
    require(hashlib.sha256(normalized).hexdigest() in {
        "dfe88f1d30fb8dbda8dcafdebfe24059aac812ccca9bcc05cd7a906a498b3898",
        "8d83b32be1ec61cb6be80c04198c1e0358726a0e180b9d53ceb7b46ff6f11f39"
    },"Unrecognized prepared file identity")
    require(len(data)>=32,"Truncated Mach-O")
    magic,cpu,subtype,kind,ncmds,size=struct.unpack_from('<6I',data)
    require(magic==0xfeedfacf and cpu==0x100000c and subtype==0 and kind==6,"Unsupported Mach-O type")
    require(0<ncmds<=64 and 8*ncmds<=size<=0x4000-32 and 32+size<=len(data),"Invalid load-command bounds")
    at=32
    for _ in range(ncmds):
        require(at+8<=32+size,"Truncated load command")
        cmd,n=struct.unpack_from('<II',data,at)
        require(n>=8 and n%8==0 and at+n<=32+size,"Invalid load command")
        if cmd==0x19:
            require(n>=72,"Truncated segment")
            sections=struct.unpack_from('<I',data,at+64)[0]
            require(sections<=16 and 72+80*sections==n,"Invalid section count")
        at+=n
    require(at==32+size,"Trailing load-command bytes")
    segs,info=wrap.parse(data)
    require([x['name'] for x in segs]==['__TEXT','__DATA','__LINKEDIT'],"Unsupported segment layout")
    text=wrap.seg_of(segs,'__TEXT');ds=wrap.seg_of(segs,'__DATA')
    require((text['vmaddr'],text['vmsize'],text['fileoff'],text['filesize'])==(0,0x1fcc000,0,0x1fcc000),"Unexpected text layout")
    require((ds['vmaddr'],ds['vmsize'],ds['fileoff'],ds['filesize'])==(0x1fcc000,0x6e0000,0x1fcc000,0x540000),"Unexpected data layout")
    require(ds['fileoff']+ds['filesize']<=len(data),"Truncated data")
    require(hashlib.sha256(data[0x4000:text['filesize']]).hexdigest()==TEXT_SHA,"Unrecognized prepared code")
    require(hashlib.sha256(data[ds['fileoff']:ds['fileoff']+ds['filesize']]).hexdigest()==DATA_SHA,"Unrecognized prepared data")
    elf=wrap.sect(segs,'__TEXT','__klelf');code=wrap.sect(segs,'__TEXT','__kltext');stat=wrap.sect(segs,'__TEXT','__klstat')
    require(elf and code and stat and elf['addr']==BASE,"Missing guest sections")
    require(code['offset']==code['addr'] and code['addr']==0xea8310 and code['size']==0x1114da0,"Unexpected code section")
    require(stat['addr']==0x1fcbfc0 and stat['size']==36 and stat['offset']==stat['addr'],"Unexpected translation record")
    require(not any(data[BASE-512:BASE]),"Bridge reservation is not empty")
    return segs,info,text,ds,elf,code,stat

parser=argparse.ArgumentParser(description=__doc__)
parser.add_argument('input',type=Path);parser.add_argument('-o','--output',required=True,type=Path)
parser.add_argument('--platform',choices=['macos','visionos'])
args=parser.parse_args()
source=args.input.resolve();out=args.output.absolute()
require(out.resolve()!=source,"Never overwrite the input")
require(not out.exists(),"Output already exists")
data=source.read_bytes();segs,info,text,ds,elf,code,stat=qualify(data)
base=elf['addr'];stub=base-512
config={'source_elf_sha256':ELF_SHA,'prepared_input_sha256':hashlib.sha256(data).hexdigest()}
patches={0x128e030:(0x941fb1bc,'bl L_kl_hla_aim_a'),0x137b894:(0x941bfba3,'bl L_kl_hla_aim_b'),
         0x137b8b0:(0xfd44570e,'ldr d14, [sp, #0xd8]'),0x137b8b4:(0xbd48b30f,'ldr s15, [sp, #0xe0]')}
for va,(expected,_) in patches.items():require(struct.unpack_from('<I',data,base+va)[0]==expected,f"Unexpected instruction at {va:x}")
out.parent.mkdir(parents=True,exist_ok=True)
workspace=tempfile.TemporaryDirectory(prefix='.hla-aim-',dir=out.parent)
D=Path(workspace.name)
def inc(start,end):
    require(0<=start<=end<=len(data),"Invalid source range")
    return f'.incbin {json.dumps(str(source),ensure_ascii=False)}, {start}, {end-start}' if start<end else ''

def bridge(route):
    label='L_kl_hla_aim_'+('a' if route==0 else 'b')
    lines=[label+':','stp x29, x30, [sp, #-32]!','mov x29, sp','stp x0, x8, [sp, #16]',
           f'bl _kl_libserver_f{base+0x1a7a720:x}','ldp x2, x3, [sp, #16]']
    if route==1:
        # Only this callsite's unused matrix row carries original tracked angles.
        # Paired downstream loads use it even when the optional handler is nil.
        lines+=['ldr d0, [x2, #0x8a8]','ldr s1, [x2, #0x8b0]',
                'str d0, [x3]','str s1, [x3, #8]']
    lines+=['adrp x17, L_kl_hla_aim_cell@PAGE','add x17, x17, L_kl_hla_aim_cell@PAGEOFF',
            'ldar x16, [x17]',f'cbz x16, L_kl_hla_return_{route}',
            'ldr x0, [x17, #8]',f'mov w1, #{route}','blr x16',
            f'L_kl_hla_return_{route}:','ldr x8, [sp, #24]','ldp x29, x30, [sp], #32','ret',
            f'.space 128-(.-{label})']
    return lines

lines=['// Exact prepared image with two signed bridge stubs; fallback always works.',
       '.section __TEXT,__klx18,regular,pure_instructions','.p2align 14',inc(16384,stub),
       '.section __TEXT,__klaimcode,regular,pure_instructions','.p2align 4']
lines+=bridge(0)+bridge(1)
lines+=['L_kl_hla_aim_header:','.ascii "KLAIM001"','.long 1','.long 96',
        f'.quad {base}',f'.quad {0x1a7a720}',f'.quad {0x128e030}',f'.quad {0x137b894}',f'.quad {0x137b8b0}',f'.quad {0x137b8b4}',
        '.byte '+','.join(str(x) for x in bytes.fromhex(config['source_elf_sha256'])),'.space 512-(.-L_kl_hla_aim_a)',
        '.section __TEXT,__klelf,regular,pure_instructions','.globl _klepton_guest_libserver',
        '_klepton_guest_libserver:',inc(base,code['addr']),
        '.section __TEXT,__kltext,regular,pure_instructions']
starts=[s for s in wrap.function_starts(data,info.get('fs')) if code['addr']<=s<code['addr']+code['size']]
require(base+0x1a7a720 in starts,"Original matrix accessor is not a function start")
starts=set(starts)
cutset={code['addr'],code['addr']+code['size'],*starts}
for va in patches:cutset.update([base+va,base+va+4])
cuts=sorted(cutset)
for start,end in zip(cuts,cuts[1:]):
    if start in starts:lines.append(f'_kl_libserver_f{start:x}:')
    if start-base in patches:
        require(end==start+4,"Patch does not cover one instruction");lines.append(patches[start-base][1])
    else:lines.append(inc(start,end))
lines+=['.section __TEXT,__klconst',inc(code['addr']+code['size'],stat['addr']),
        '.section __TEXT,__klstat','.p2align 3',inc(stat['addr'],stat['addr']+stat['size']),
        '.section __DATA,__kldata','.p2align 14',inc(ds['fileoff'],ds['fileoff']+ds['filesize']),
        f'.zerofill __DATA,__klbss,_kl_libserver_bss,{ds["vmsize"]-ds["filesize"]},0',
        '.zerofill __DATA,__klaim,L_kl_hla_aim_cell,16,3']
asm=D/'bridge.s';asm.write_text('\n'.join(x for x in lines if x)+'\n')
platform=args.platform or ('macos' if info['platform']==1 else 'visionos')
require(platform in ['macos','visionos'],"Unsupported output platform")
sdk,target=('macosx','arm64-apple-macos14.0') if platform=='macos' else ('xros','arm64-apple-xros26.0')
final_out=out
out=D/('libserver-'+platform)
require(not out.exists(),"Temporary output already exists")
cmd=['xcrun','--sdk',sdk,'clang','-target',target,'-dynamiclib','-nostdlib','-lSystem','-install_name','@rpath/libserver.framework/libserver','-o',str(out),str(asm)]
(D/f'link-{platform}.json').write_text(json.dumps(cmd,indent=2)+'\n')
c=subprocess.run(cmd,capture_output=True,text=True);(D/f'link-{platform}.log').write_text(c.stdout+c.stderr);require(c.returncode==0,c.stderr)
subprocess.run(['codesign','--force','--sign','-','--timestamp=none',str(out)],check=True)
subprocess.run(['codesign','--verify','--strict',str(out)],check=True)
new=out.read_bytes();newsegs,newinfo=wrap.parse(new)
ne=wrap.sect(newsegs,'__TEXT','__klelf');nt=wrap.seg_of(newsegs,'__TEXT');nd=wrap.seg_of(newsegs,'__DATA');ns=wrap.sect(newsegs,'__TEXT','__klaimcode');cell=wrap.sect(newsegs,'__DATA','__klaim')
require(ne['addr']==base and nt['vmsize']==text['vmsize'],"Image/text addresses changed")
require(ns['addr']==stub and ns['size']==512 and cell['size']==16 and cell['flags']&255==1,"Bridge sections changed")
require(cell['addr']==ds['vmaddr']+ds['vmsize'],"Binding cell moved")
require(nd['vmaddr']==ds['vmaddr'],"Original data moved")
# All former payload bytes stay fixed except the declared pool reservation and four instructions.
expected=bytearray(data[16384:text['filesize']]);actual=new[16384:nt['filesize']]
allowed=set(range(stub-16384,base-16384))
for va in patches:allowed.update(range(base+va-16384,base+va-16384+4))
changed={i for i,(a,b) in enumerate(zip(expected,actual)) if a!=b};require(len(expected)==len(actual) and changed<=allowed,"Unexpected text modification")
require(new[nd['fileoff']:nd['fileoff']+ds['filesize']]==data[ds['fileoff']:ds['fileoff']+ds['filesize']],"Original data bytes changed")
for va,offset in [(0x128e030,0),(0x137b894,128)]:
    pc=base+va;word=struct.unpack_from('<I',new,pc)[0];require(word&0xfc000000==0x94000000,"Expected a BL instruction")
    imm=word&0x3ffffff;imm=imm-(1<<26) if imm&(1<<25) else imm
    require(pc+4*imm==stub+offset,"Bridge branch target differs")
require(struct.unpack_from('<I',new,base+0x137b8b0)[0]==0xfd406fee,"First angle carrier load differs")
require(struct.unpack_from('<I',new,base+0x137b8b4)[0]==0xbd40e3ef,"Second angle carrier load differs")
require(new[stub+256:stub+264]==b'KLAIM001',"Bridge metadata differs")
result={'platform':platform,'input_sha256':config['prepared_input_sha256'],'output':str(out),'output_sha256':hashlib.sha256(new).hexdigest(),'elf_base':base,'stubs_at':[stub,stub+128],'native_binding_cell_at':cell['addr'],'native_binding_zero_initialized':True,'data_vm_growth_bytes':nd['vmsize']-ds['vmsize'],'text_bytes_changed':len(changed),'text_changes_only_in_declared_regions':True,'original_writable_file_bytes_preserved':True,'strict_signature_verified':True,'runtime_tested':False,'physical_validation':False}
os.replace(out,final_out)
result['output']=str(final_out)
final_out.with_name(final_out.name+'.aim.json').write_text(json.dumps(result,indent=2)+'\n')
workspace.cleanup()
print(json.dumps(result,indent=2))
