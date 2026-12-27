import json,urllib.request,urllib.parse,time,datetime,re
from concurrent.futures import ThreadPoolExecutor
UA={'User-Agent':'Mozilla/5.0 (Linux; Android 13; SM-N986B) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0.0.0 Mobile Safari/537.36'}
def go(name,url,body=None,f=lambda d:d):
    t=time.time()
    try:
        h=dict(UA)
        if body: h['Content-Type']='application/json'
        r=urllib.request.urlopen(urllib.request.Request(url,json.dumps(body).encode() if body else None,h),timeout=12)
        d=f(json.loads(r.read())); print(name,'OK',len(d),round(time.time()-t,1),d[:4])
    except Exception as e: print(name,'FAIL',str(e)[:90])
src=open('a/lib/core/services/local_recommendation_service.dart').read()
def lst(n): return re.findall(r"'(https://[^']+)'",src.split(n+' = [')[1].split('];')[0])
inv,pip=lst('_invidiousInstances'),lst('_pipedInstances')
iv=lambda d:[(v.get('title'),v.get('viewCount'),v.get('publishedText')) for v in d if v.get('videoId')]
pv=lambda d:[(v.get('title'),v.get('views'),v.get('uploadedDate')) for v in (d['items'] if isinstance(d,dict) else d)]
jobs=[]
for b in inv:
    jobs+= [(f'{b} trending',b+'/api/v1/trending',None,iv),(f'{b} popular',b+'/api/v1/popular',None,iv),(f'{b} weekviews',b+'/api/v1/search?q=documentary&type=video&sort=views&date=week',None,iv)]
for b in pip: jobs+=[(f'{b} trending',b+'/trending?region=US',None,pv),(f'{b} search',b+'/search?q=documentary&filter=videos',None,pv)]
month=(datetime.datetime.utcnow()-datetime.timedelta(days=30)).strftime('%Y-%m-%dT00:00:00.000Z')
for s in ['-views','-likes','-trending']:
    jobs.append(('sepia '+s,'https://sepiasearch.org/api/v1/search/videos?'+urllib.parse.urlencode({'sort':s,'count':30,'start':0,'startDate':month}),None,lambda d:[(v['name'],v['views'],v['publishedAt'][:10]) for v in d['data']]))
now=int(time.time())
for o in (['trending_group','trending_mixed'],['trending_mixed'],['effective_amount'],['trending_score']):
    jobs.append(('odysee '+str(o),'https://api.na-backend.odysee.com/api/v1/proxy?m=claim_search',{'jsonrpc':'2.0','id':1,'method':'claim_search','params':{'page':1,'page_size':30,'claim_type':['stream'],'stream_types':['video'],'order_by':o,'release_time':f'>{now-30*86400}','has_source':True,'no_totals':True}},lambda d:[(v['value'].get('title'),datetime.date.fromtimestamp(int(v['value'].get('release_time',0))).isoformat()) for v in d['result']['items']]))
for s in ['week desc','downloads desc','month desc']:
    jobs.append(('archive '+s,'https://archive.org/advancedsearch.php?'+urllib.parse.urlencode({'q':'mediatype:(movies)','fl[]':['identifier','title','week','downloads'],'sort[]':s,'rows':30,'page':1,'output':'json'},doseq=True),None,lambda d:[(v.get('title'),v.get('week')) for v in d['response']['docs']]))
with ThreadPoolExecutor(8) as p: list(p.map(lambda j:go(*j),jobs))
