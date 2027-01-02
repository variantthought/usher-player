import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:usher_player/core/models/video_item.dart';
import 'package:usher_player/core/services/feed_engine.dart';
import 'package:usher_player/core/services/feed_subjects.dart';
import 'package:usher_player/core/services/local_recommendation_service.dart';
import 'package:usher_player/core/storage/local_library.dart';
import 'package:usher_player/router/player_router.dart';
class Lib extends LocalLibrary {
  @override List<VideoItem> history=[]; @override List<VideoItem> bookmarks=[];
  @override List<String> boostedTopics=[]; @override List<FavoriteChannel> favoriteChannels=[];
  @override bool isProviderEnabled(String k)=>k!='twitch';
  @override Future<void> init() async {}
  Map<String,int> at={}; @override int? playedAt(VideoItem v)=>at[v.originalUrl];
}
FavoriteChannel yt(String n,String id)=>FavoriteChannel(id:'youtube_$id',name:n,channelId:id,platform:VideoPlatform.youtube);
VideoItem vid(String t,String c,[List<String> tags=const[]])=>VideoItem(id:t,title:t,channelName:c,source:VideoPlatform.youtube,originalUrl:'https://www.youtube.com/watch?v=${t.hashCode.abs().toString().padLeft(11,'0')}',tags:tags);
Future<void> show(String name,Lib lib,List<String?> tabs) async {
  final e=FeedEngine(library:lib,source:LocalRecommendationService(library:lib));
  for(final t in tabs){
    final c=Stopwatch()..start(); final run=e.open(t); final had=run.showWaiting();
    print('##### $name / ${t??'All'} at once: ${run.cards.length} full=$had');
    await run.renew(keep:()=>0,onChange:(){print('   change at ${c.elapsedMilliseconds} ms: ${run.cards.length} cards working=${run.isWorking}');});
    while(run.isWorking){await Future.delayed(const Duration(milliseconds:100));}
    print('   done ${c.elapsedMilliseconds} ms, empty ${run.emptySites}');
    for(final (i,k) in run.cards.indexed){final v=k.video;final d=v.publishedAt==null?'?':'${DateTime.now().difference(v.publishedAt!).inDays}d';
      print('   ${(i+1).toString().padLeft(2)} ${FeedEngine.siteOf(v).padRight(8)} ${d.padLeft(5)} [${k.reason.text}] ${v.channelName} | ${v.title} {${SubjectFinder.find(v.title,tags:v.tags,channel:v.channelName).join(' ')}}');}
  }
}
void main(){
  test('live',() async {
    HttpOverrides.global=null;
    await show('NEW USER',Lib(),[null,'youtube','peertube']);
    final f=Lib()..favoriteChannels=[yt('PBS NewsHour','UC6ZFN9Tx6xh-skXCuRHCDpQ'),yt('Marques Brownlee','UCBJycsmduvYEL83R_U4JriQ'),yt('Veritasium','UCHnyfMqiRRG1u-2MsSQLbXA'),yt('ARTE Découverte','UCsT0YIqwnpJCM-mx7-gSA4Q'),yt('CNN','UCupvZG-5ko_eiXAupbDfxWQ')]
      ..bookmarks=[vid('How to build a wooden boat at home','Sam'),vid('Quantum computing explained simply','Sci')]
      ..boostedTopics=['jazz piano','electric bike'];
    final d=vid('Doctor Doom trailer breakdown','Movies'); f.history=[d]; f.at[d.originalUrl]=DateTime.now().millisecondsSinceEpoch; 
    await show('FAVORITES',f,[null,'youtube','odysee','archive']);
  },timeout:const Timeout(Duration(minutes:6)));
}
