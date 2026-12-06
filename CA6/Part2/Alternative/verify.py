"""Valida recolha real e exporta evidências sem incluir credenciais."""
import json
import os
import time
import urllib.request
from datetime import datetime, timezone
from pathlib import Path
url = os.environ.get('ZABBIX_URL', 'http://localhost:8082/api_jsonrpc.php')
token = None
def api(method, params):
    body = dict(jsonrpc='2.0', method=method, params=params, id=1)
    if token: body['auth'] = token
    request = urllib.request.Request(url,json.dumps(body).encode(),{'Content-Type':'application/json-rpc'})
    with urllib.request.urlopen(request, timeout=30) as response: data=json.load(response)
    if 'error' in data: raise RuntimeError(data['error'])
    return data['result']
token=api('user.login',{'username':os.environ.get('ZABBIX_USER','Admin'),'password':os.environ['ZABBIX_PASSWORD']})
hosts=api('host.get',{'filter':{'host':['CA6-app','CA6-db','CA6-proxy','CA6-monitoring']},'output':['hostid','host']})
assert len(hosts)==4, hosts
for attempt in range(30):
    items=api('item.get',{'hostids':[h['hostid'] for h in hosts],'output':['itemid','hostid','name','key_','lastvalue','lastclock','state','error','value_type']})
    invalid=[i for i in items if i['state']!='0' or time.time()-int(i['lastclock'])>120]
    if len(items)==19 and not invalid: break
    time.sleep(5)
else: raise RuntimeError({'invalid_items':invalid,'count':len(items)})
# Os masters contêm a exposição completa; a evidência conserva apenas o estado.
for item in items:
    if item['value_type']=='4': item['lastvalue']='[texto de métricas recolhido; omitido nesta evidência]'
result={'timestamp':datetime.now(timezone.utc).isoformat(),'hosts':hosts,'items':items,'triggers':api('trigger.get',{'hostids':[h['hostid'] for h in hosts],'output':['description','priority','value','state','error']}),'dashboards':api('dashboard.get',{'filter':{'name':['CA6 - Zabbix']},'output':['dashboardid','name']})}
assert len(result['triggers'])==9 and all(t['state']=='0' and not t['error'] for t in result['triggers']), result['triggers']
assert len(result['dashboards'])==1, result['dashboards']
out=Path(__file__).resolve().parent.parent/'evidence'/'zabbix-validation.json'
out.write_text(json.dumps(result,ensure_ascii=False,indent=2)+'\n',encoding='utf-8')
print(f'4 hosts, {len(items)} itens com dados e dashboard verificados; evidência: {out}')
api('user.logout',[])
