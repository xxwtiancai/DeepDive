"""Run with Python-Markdown 3.8.2 from the project root. Self-contained HTML."""
from pathlib import Path
import re, html, markdown
import os

root = Path(__file__).resolve().parents[1]
os.chdir(root)
template = (root / "tools/reader.html").read_text()
sections = re.split(r'^## (\d+)　(.+)$',Path('DeepDive.md').read_text(),flags=re.M)
diagrams = {
    'host': [('用户目标与约束','确认交付条件、权限和禁止项'), ('只读调查与滚动计划','按现场事实分解任务，选择当前可推进的对象'), ('观察与派发','核对窗口、控件、授权和最新指令，由原生宿主执行')],
    'exec': [('取最新视图','原图和控件树留在本机'), ('尝试本地定位','唯一目标直接操作，歧义时请求模型'), ('复核后派发','按新视图核验目标和授权'), ('回读再推进','证据不唯一就暂停核对')]
}
def graphic(key):
    flow='<figure class="flow">' + ''.join('<div><b>'+h+'</b><span>'+v+'</span></div>' for h,v in diagrams[key])
    if key=='host':
        flow+='<aside><div><b>核验通过</b><span>写入证据 → 推进依赖 → 最终复核</span></div><div><b>未通过或结果未知</b><span>对账 → 局部修复或安全暂停</span></div></aside><figcaption>每次重新决策都读最新状态。所有必要结果通过核验才能宣布完成。</figcaption>'
    return flow+'</figure>'

def budget():
    return """<form id="budget" onsubmit="return false">
    <h3>估算模型调用成本</h3>
    <div class="controls">
    <label>每次任务的快模型调用次数<input type="number" id="calls" value="96" min="0" max="5000" required></label>
    <label>规划与复核模型调用次数<input type="number" id="plans" value="8" min="0" max="10000" required></label>
    <label>严格成功率（%）<input type="number" id="success" value="50" min="0" max="100" step="any" required></label>
    </div>
    <div class="controls result" aria-live="polite"><div>每次尝试<strong id="attempt"></strong></div>
    <div>每成功一次<strong id="won"></strong></div><div>360 次执行费用<strong id="many"></strong></div></div>
    <small>其余用量和单价沿用上表。360 次执行按同一调用量估算。实际成本以账单为准。</small>
    </form>"""

sources={}
def ref(m):
    p=m[1]
    if p.startswith(('https://','http://','#')):
        return m[0]
    if re.match(r'(docs/)?\d\d-.*md$',p):
        return 'href="#appendix-'+Path(p).name[:2]+'"'
    # Guides outside the numbered design appendices remain linked in the repo.
    if p.endswith('.md') and (root / 'docs' / p).is_file() and '/' not in p:
        return 'href="docs/'+p+'"'
    path=Path(p.removeprefix('../'))
    if not path.is_file():
        raise ValueError(path)
    ident='source-'+path.name.replace('.','-')
    sources[ident]=path
    return 'href="#'+ident+'"'

def md(body,key=''):
    body=re.sub(r'```mermaid.*?```','\n\nFLOW_SLOT\n\n',body,flags=re.S)
    if key=='03':
        body=re.sub(r'```text.*?```','\n\nFLOW_SLOT\n\n',body,count=1,flags=re.S)
    result=markdown.markdown(body,extensions=['tables','fenced_code','sane_lists'])
    result=re.sub(r'href="([^"]+)"',ref,result)
    result=result.replace('<table>','<div class="grid"><table>').replace('</table>','</table></div>')
    result=result.replace('<p>FLOW_SLOT</p>',graphic('exec' if key=='a05' else 'host'))
    return result.replace("<!--BUDGET-->",budget())

intro=md(sections[0].split('\n',3)[-1])
nav=main=''
titles=['长程任务目标','研究证据','运行时架构','规划与记忆','实时交互','核验与恢复','模型与预算','评测与门槛','实施计划','技术附录']
for i in range(1,len(sections),3):
    key,title,body=sections[i:i+3]
    nav+=f'<a href="#s{key}"><span>{key}</span>{titles[int(key)-1]}</a>'
    main+=f'<section id="s{key}"><h2><em>{key}</em>{title}</h2>{md(body,key)}</section>'
for p in sorted(Path('docs').glob('*.md')):
    if p.name == '04-demonstration.md' or not re.match(r'^(?:[0-9]{2}-|m0[.])', p.name):
        continue
    title,body=p.read_text().split('\n',1)
    key=p.name[:2]
    main+=f'<details class="appendix" id="appendix-{key}"><summary>附录 {html.escape(title[2:])}</summary>{md(body,"a"+key)}</details>'
main+='<h3>实验文件与代码</h3>'
for ident,path in sources.items():
    main+=f'<details id="{ident}"><summary>{html.escape(str(path))}</summary><pre>{html.escape(path.read_text())}</pre></details>'
page=template.replace('{{NAV}}',nav).replace('{{INTRO}}',intro).replace('{{MAIN}}',main)
assert 'FLOW_SLOT' not in page and page.count('id="budget"')==1 and all('id="'+v+'"' in page for v in re.findall('href="#([^"]+)"',page))
Path('DeepDive.html').write_text(page)
