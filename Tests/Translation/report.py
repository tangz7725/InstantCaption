from pathlib import Path
import statistics,math,json
d=Path('.deps/comparison')
folder=Path('Tests/Translation')
cases=[s.split('\t') for s in (folder/'cases.tsv').read_text().splitlines()]
models={'M2M100':[(int(s.split('\t')[0]),s.split('\t')[1]) for s in (d/'base.tsv').read_text().splitlines()]}
for key,name in [('hy','Hy-MT2'),('hy-sub','Hy-MT2 字幕提示'),('gemma','TranslateGemma')]:
    if (d/(key+'.jsonl')).exists():
        models[name]=[json.loads(s) for s in (d/(key+'.jsonl')).read_text().splitlines()]
n=len(cases)
result=['# 本机翻译对照测试','', '英语 48 条，日语和韩语各 8 条，每条 3 轮。预热后顺序翻译，记录从提交文本到完整译文返回的毫秒数。P95 采用最接近的上取整秩。M2M100 使用项目 C++ 接口和简体转换，另三组使用 llama.cpp 本机 HTTP 接口及各模型的对话模板，温度为 0，复用提示前缀。仅测试文本，无语音转写、字幕排队和渲染。样本包含半句，不能折算为总体准确率。','', '|模型|中位耗时|P95|英语中位|英语 P95|日语中位|韩语中位|','|---|---:|---:|---:|---:|---:|---:|']
for key,rows in models.items():
    assert len(rows)==3*n
    vals=sorted(r[0] for r in rows)
    print(key,len(vals),sum(len(set(r[1] for r in rows[i::n]))>1 for i in range(n)),set(r[3] for r in rows if len(r)>2))
    stats=[statistics.median(vals),vals[math.ceil(len(vals)*.95)-1]]+[statistics.median(r[0] for i,r in enumerate(rows) if cases[i%n][0]==lang) for lang in ['en','ja','ko']]
    english=sorted(r[0] for i,r in enumerate(rows) if cases[i%n][0]=='en')
    stats.insert(3,english[math.ceil(.95*len(english))-1])
    result+=['|'+key+'|'+'|'.join(map(str,stats))+'|']
result+=['','## 第一轮完整译文','']
for i in sorted(range(n),key=lambda i:cases[i][0]):
    lang,source=cases[i]
    result.extend([f'### {i+1}. {source}',''])
    for name,rows in models.items():
        result.append(f'- **{name}**　{rows[i][1]}')
    result.append('')
(folder/'对照结果.md').write_text('\n'.join(result))
print('\n'.join(result[6:10]))
