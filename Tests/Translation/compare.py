"""Run from repo root with both Q8 GGUFs and llama.cpp under .deps/comparison."""
import json, pathlib, subprocess, time, sys, http.client, secrets, socket
d=pathlib.Path('.deps/comparison')
cases=[row.split('\t') for row in pathlib.Path('Tests/Translation/cases.tsv').read_text().splitlines()]
key=secrets.token_hex(20)
def query(route, body=None):
    c=http.client.HTTPConnection('127.0.0.1',port,timeout=45)
    try:
        c.request('GET' if body is None else 'POST','/'+route,None if body is None else json.dumps(body),headers={'Content-Type':'application/json','Authorization':'Bearer '+key})
        r=c.getresponse()
        obj=json.loads(r.read())
        if r.status!=200: raise ValueError(obj)
        return obj
    finally:
        c.close()

def run(tag):
    model=next(d.glob(('Hy*' if tag.startswith('hy') else 'translate*')+'.gguf'))
    args=[str(d/'bin/llama-server'),'-m',str(model),'--host','127.0.0.1','--port',str(port),'--offline','--no-webui','--api-key',key,'-lv','4','-ngl','99','-np','1','-c','2048','-t','4']
    log=(d/(tag+'-server.log')).open('w')
    proc=subprocess.Popen(args,stdout=log,stderr=log)
    try:
        for _ in range(240):
            if proc.poll() is not None: raise RuntimeError('startup failed')
            try:
                if query('health').get('status')=='ok': break
            except (OSError,ValueError): time.sleep(.25)
        else: raise TimeoutError('startup')
        def translate(code,text):
            lang={'en':'English','ja':'Japanese','ko':'Korean'}[code]
            if tag.startswith('hy'):
                prompt='<｜hy_begin▁of▁sentence｜><｜hy_User｜>将以下文本翻译成中文，注意只需要输出翻译后的结果，不要额外解释：\n\n'+text+'<｜hy_Assistant｜>'
                if tag=='hy-sub':
                    prompt=prompt.replace('将以下文本翻译成中文，注意只需要输出翻译后的结果，不要额外解释：','将以下会议字幕译成自然、简洁的简体中文。保留数字、币种、否定和时间。原文未说完时保留半句，不补写。只输出译文。')
            else:
                prompt=f'<start_of_turn>user\nYou are a professional {lang} ({code}) to Chinese (zh) translator. Your goal is to accurately convey the meaning and nuances of the original {lang} text while adhering to Chinese grammar, vocabulary, and cultural sensitivities.\nProduce only the Chinese translation, without any additional explanations or commentary. Please translate the following {lang} text into Chinese:\n\n\n{text}<end_of_turn>\n<start_of_turn>model\n'
            start=time.perf_counter()
            out=query('completion',dict(prompt=prompt,n_predict=96,temperature=0,seed=42,cache_prompt=True,stop=['<end_of_turn>','<｜hy_place▁holder▁no▁2｜>']))
            ms=round(1000*(time.perf_counter()-start))
            return [ms,out['content'].strip(),out['tokens_predicted'],out['stop_type']]
        print(tag,translate('en','Good morning.'),flush=True)
        with (d/(tag+'.jsonl')).open('w') as f:
            for rep in range(3):
                for i,(code,text) in enumerate(cases):
                    result=translate(code,text)
                    print(json.dumps(result,ensure_ascii=False),file=f,flush=True)
                    if rep==0: print(i,*result,flush=True)
    finally:
        proc.terminate()
        try: proc.wait(8)
        except subprocess.TimeoutExpired: proc.kill();proc.wait()
        log.close()
for tag in sys.argv[1:]:
    with socket.socket() as sock:
        sock.bind(('127.0.0.1',0))
        port=sock.getsockname()[1]
    run(tag)
