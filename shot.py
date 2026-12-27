import json,sys,time
from playwright.sync_api import sync_playwright
now=int(time.time()*1000)
def v(i,t,ch,tags=[]): return {'id':'yt_'+i,'title':t,'channelName':ch,'source':'youtube','originalUrl':'https://www.youtube.com/watch?v='+i,'durationSeconds':600,'tags':tags}
fav=lambda n,c:{'id':'youtube_'+c,'name':n,'channelId':c,'platform':'youtube'}
watched=v('ccccccccccc','Coral reefs explained','Someone')
lib={'app':'usher','schemaVersion':4,'hideWatchedInFeed':True,'favoriteChannels':[fav('Veritasium','UCHnyfMqiRRG1u-2MsSQLbXA'),fav('Kurzgesagt','UCsXVk37bltHxD1rDPwtNM8Q'),fav('3Blue1Brown','UCYO_jab_esuFRV4b17AJtAw')],
 'bookmarks':[v('aaaaaaaaaaa','Quantum physics lecture','Prof',['quantum physics']),v('bbbbbbbbbbb','Classical guitar concert','Hall')],'boostedTopics':['ancient egypt'],'history':[watched],'playedAt':{watched['originalUrl']:now},'explicitInteractionCount':9}
KEY=sys.argv[1]
with sync_playwright() as p:
    b=p.chromium.launch()
    for name,w,h in [('phone',412,900),('wide',1280,900)]:
        c=b.new_context(viewport={'width':w,'height':h},locale='en-US'); pg=c.new_page()
        pg.on('console',lambda m:print('console',m.type,m.text[:200]) if m.type=='error' else None); pg.on('pageerror',lambda e:print('pageerror',str(e)[:300]))
        pg.goto('http://localhost:8080/'); pg.evaluate('([k,x])=>localStorage.setItem(k,x)',[KEY,json.dumps(lib)]); pg.reload()
        t=time.time(); time.sleep(28)
        ok=pg.get_by_text('Got it'); 
        if ok.count() and ok.first.is_visible(): ok.first.click()
        for i in range(12 if name=='phone' else 6):
            pg.screenshot(path=f'shots/{name}{i:02d}.png'); pg.mouse.move(w/2,h/2); pg.mouse.wheel(0,680); time.sleep(1.2)
        c.close()
