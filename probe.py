import json,urllib.request,urllib.parse,time,datetime
UA={'User-Agent':'Mozilla/5.0 (Linux; Android 13) Chrome/131.0','Origin':'https://usherplayer.com'}
def go(name,url,body=None,f=lambda d:d):
    try:
        h=dict(UA); 
        if body: h['Content-Type']='application/json'
        r=urllib.request.urlopen(urllib.request.Request(url,json.dumps(body).encode() if body else None,h),timeout=15)
        c=r.headers.get('Access-Control-Allow-Origin'); d=f(json.loads(r.read())); print(name,'OK',len(d),'cors',c,d[:5])
    except Exception as e: print(name,'FAIL',str(e)[:90])
m=(datetime.datetime.utcnow()-datetime.timedelta(days=30)).strftime('%Y-%m-%dT00:00:00.000Z')
pt=lambda d:[(v['name'][:50],(v.get('language') or {}).get('id'),v['likes'],v['views']) for v in d['data']]
for l in ['en','fr']:
    go('sepia '+l,'https://sepiasearch.org/api/v1/search/videos?'+urllib.parse.urlencode({'sort':'-likes','count':30,'start':0,'startDate':m,'languageOneOf':l,'nsfw':'false'}),None,pt)
    go('odysee '+l,'https://api.na-backend.odysee.com/api/v1/proxy?m=claim_search',{'jsonrpc':'2.0','id':1,'method':'claim_search','params':{'page':1,'page_size':30,'claim_type':['stream'],'stream_types':['video'],'order_by':['trending_mixed'],'any_languages':[l],'release_time':f'>{int(time.time())-30*86400}','has_source':True,'no_totals':True}},lambda d:[(v['value'].get('title','')[:50],v['value'].get('languages')) for v in d['result']['items']])
for q in ['language:(eng OR English)','language:(fre OR fra OR French)']:
    go('archive '+q,'https://archive.org/advancedsearch.php?'+urllib.parse.urlencode({'q':'mediatype:(movies) AND '+q,'fl[]':['identifier','title','language','week'],'sort[]':'week desc','rows':30,'page':1,'output':'json'},doseq=True),None,lambda d:[(v.get('title','')[:50],v.get('week')) for v in d['response']['docs']])
go('nadeko popular','https://inv.nadeko.net/api/v1/popular',None,lambda d:[(v['title'][:50],v.get('viewCount')) for v in d])
for r in ['US','FR']: go('coffee '+r,'https://api.piped.private.coffee/trending?region='+r,None,lambda d:[(v['title'][:50],v.get('views'),v.get('duration')) for v in d])
