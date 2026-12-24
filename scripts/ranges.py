"""Resume a local Whisper download in verified ranges without modifying partial files."""
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path
import hashlib,json,subprocess,time
root=Path('.deps/backup')
meta=json.loads((root/'meta.json').read_text())
step=8*1024*1024
def checksum(path):
    with path.open('rb') as f:
        return hashlib.file_digest(f,'sha256').hexdigest()
def fetch(name):
    item=next(x for x in meta['siblings'] if x['rfilename']==name)
    length=item['size']
    expected=item['lfs']['sha256']
    target=root/name
    if target.exists() and checksum(target)==expected: return
    folder=root/(name+'.chunks')
    folder.mkdir(exist_ok=True)
    seed=target if name=='ggml-small.bin' else root/'turbo.first'
    if seed.exists():
        with seed.open('rb') as f:
            for start in range(0,seed.stat().st_size//step*step,step):
                (folder/str(start)).write_bytes(f.read(step))
    url='https://huggingface.co/ggerganov/whisper.cpp/resolve/'+meta['sha']+'/'+name
    def part(start):
        path=folder/str(start)
        end=min(start+step,length)
        for n in range(10):
            if path.exists() and path.stat().st_size==end-start: return path
            code=subprocess.run(['curl','-fsSL','--range',f'{start}-{end-1}','--max-filesize',str(end-start),'--connect-timeout','20','--speed-time','20','--speed-limit','16000',url,'-o',str(path),'-w','%{response_code}'],capture_output=True)
            if code.returncode==0 and code.stdout==b'206' and path.stat().st_size==end-start:
                print(name,start,end,flush=True)
                return path
            print('retry',start,n,code.stdout[:3],code.stderr[:80],flush=True)
            time.sleep(min(30,2**n))
        raise IOError(start)
    tmp=folder/'complete'
    with ThreadPoolExecutor(max_workers=8) as pool,tmp.open('wb') as out:
        for path in pool.map(part,range(0,length,step)):
            out.write(path.read_bytes())
    if checksum(tmp)!=expected: raise IOError("checksum mismatch")
    tmp.replace(target)
    print(name,"verified",flush=True)
fetch("ggml-small.bin")
fetch("ggml-large-v3-turbo.bin")
