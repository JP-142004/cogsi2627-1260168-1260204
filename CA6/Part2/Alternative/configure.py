"""Configura uma demonstração Zabbix sem depender de Prometheus ou Grafana.
Executar com Python 3; só utiliza a biblioteca standard.
"""
import json
import os
import urllib.request

URL = os.environ.get('ZABBIX_URL', 'http://localhost:8082/api_jsonrpc.php')
token = None

def api(method, params):
    payload = {'jsonrpc': '2.0', 'method': method, 'params': params, 'id': 1}
    if token:
        payload['auth'] = token
    request = urllib.request.Request(URL, json.dumps(payload).encode(), {'Content-Type': 'application/json-rpc'})
    with urllib.request.urlopen(request, timeout=30) as response:
        result = json.load(response)
    if 'error' in result:
        raise RuntimeError(result['error'])
    return result['result']

token = api('user.login', {'username': os.environ.get('ZABBIX_USER', 'Admin'), 'password': os.environ['ZABBIX_PASSWORD']})
groups = api('hostgroup.get', {'filter': {'name': ['CA6 / dev']}})
group = groups[0]['groupid'] if groups else api('hostgroup.create', {'name': 'CA6 / dev'})['groupids'][0]
items = []
for role, ip in [('app', '192.168.56.10'), ('proxy', '192.168.56.20'), ('db', '192.168.56.30'), ('monitoring', '192.168.56.40')]:
    host = 'CA6-' + role
    hosts = api('host.get', {'filter': {'host': [host]}})
    hostid = hosts[0]['hostid'] if hosts else api('host.create', {'host': host, 'groups': [{'groupid': group}], 'tags': [{'tag': 'env', 'value': 'dev'}, {'tag': 'role', 'value': role}]})['hostids'][0]
    def item(key, name, **kwargs):
        existing = api('item.get', {'hostids': [hostid], 'filter': {'key_': [key]}})
        data = dict(hostid=hostid, key_=key, name=name, delay='15s', **kwargs)
        if existing:
            itemid = existing[0]['itemid']
            data.pop('hostid')
            api('item.update', dict(data, itemid=itemid))
        else:
            itemid = api('item.create', data)['itemids'][0]
        return itemid
    master = item('node.raw', 'Node Exporter: recolha direta', type=19, value_type=4, url=f'http://{ip}:9100/metrics', history='1h')
    # Parser do formato de exposição; não consulta o servidor Prometheus.
    def dependent(key, name, expression, extra=None):
        steps = [{'type': 22, 'params': expression + '\nvalue\n'}]
        if extra:
            steps += extra
        for step in steps:
            step.update(error_handler=0, error_handler_params='')
        return dependent_create(key, name, steps)
    def dependent_create(key, name, steps):
        existing = api('item.get', {'hostids': [hostid], 'filter': {'key_': [key]}})
        data = dict(hostid=hostid, key_=key, name=name, type=18, value_type=0, master_itemid=master, delay='0', preprocessing=steps, units='B' if key.startswith('memory.') else '')
        if existing:
            itemid = existing[0]['itemid']
            data.pop('hostid')
            api('item.update', dict(data,itemid=itemid))
        else:
            itemid = api('item.create',data)['itemids'][0]
        items.append({'id':itemid, 'name':host + ': ' + name})
        return itemid
    dependent('memory.available', 'Memória disponível', 'node_memory_MemAvailable_bytes')
    dependent('memory.total', 'Memória total', 'node_memory_MemTotal_bytes')
    # Um core é suficiente para demonstrar a transformação counter -> taxa.
    dependent('cpu.idle.rate', 'CPU0: fração idle', 'node_cpu_seconds_total{cpu="0",mode="idle"}', [{'type': 10, 'params': ''}])
    def trigger(description, expression, priority):
        found = api('trigger.get', {'hostids': [hostid], 'filter': {'description': [description]}})
        data = dict(description=description, expression=expression, priority=priority, tags=[{'tag':'env','value':'dev'}])
        if found: api('trigger.update', dict(data,triggerid=found[0]['triggerid']))
        else: api('trigger.create', data)
    trigger(host + ': sem métricas de infraestrutura', f'nodata(/{host}/node.raw,1m)=1', 4)
    trigger(host + ': CPU0 elevada', f'max(/{host}/cpu.idle.rate,2m)<0.2', 2)
    if role == 'app':
        master = item('bookstore.raw', 'Bookstore: métricas diretas', type=19, value_type=4, url=f'http://{ip}:8080/actuator/prometheus', history='1h')
        dependent('books.stored', 'Livros armazenados', 'bookstore_books_stored')
        dependent('books.added.rate', 'Livros adicionados/s', 'bookstore_books_added_total', [{'type':10,'params':''}])
        trigger('Bookstore indisponível', f'nodata(/{host}/bookstore.raw,1m)=1', 4)
# Painel simples, com valores e acesso ao histórico; filtros por grupos/hosts na UI.
widgets = [{'type':'item','name':iid['name'],'x':(i%3)*24,'y':(i//3)*3,'width':24,'height':3,'fields':[{'type':4,'name':'itemid.0','value':iid['id']},{'type':0,'name':'value_size','value':22},{'type':0,'name':'decimal_size','value':15},{'type':0,'name':'units_size','value':12},{'type':0,'name':'desc_size','value':8},{'type':0,'name':'time_size','value':6}]} for i,iid in enumerate(items)]
found = api('dashboard.get', {'filter': {'name': ['CA6 - Zabbix']}})
data = {'name':'CA6 - Zabbix','pages':[{'name':'Infraestrutura e negócio','widgets':widgets}]}
if found: api('dashboard.update', dict(data,dashboardid=found[0]['dashboardid']))
else: api('dashboard.create',data)
print(json.dumps({'hosts':api('host.get',{'groupids':[group],'output':['host','hostid']}),'items':len(items),'dashboard':'CA6 - Zabbix'},indent=2))
api('user.logout', [])
