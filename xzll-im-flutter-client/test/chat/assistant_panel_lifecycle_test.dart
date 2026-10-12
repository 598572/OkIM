import 'dart:async';
import 'dart:convert';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:xzll_im_flutter_client/models/assistant/assistant_models.dart';
import 'package:xzll_im_flutter_client/network/assistant_api.dart';
import 'package:xzll_im_flutter_client/screens/assistant/assistant_panel_logic.dart';
import 'package:xzll_im_flutter_client/services/assistant_sse_client.dart';
class Api extends AssistantApi {
 int created=0,gets=0; final pending=Completer<AssistantTaskInfo>(); bool failGet=false;
 // R0-3：createTask 可门闸挂起——复现"新 createTask 等待期间旧 fallback 返回"
 Completer<AssistantTaskInfo>? createGate;
 AssistantTaskInfo completed(String id)=>AssistantTaskInfo.fromMap({'taskId':id,'status':'SUCCEEDED','result':{'answer':'OLD ANSWER','citations':[{'msgId':'7001'}]}});
 @override Future<AssistantTaskInfo> createTask({required String clientRequestId,required String chatId,String? scope,String taskType='SUMMARY',required int rangeStartMs,required int rangeEndMs,String? question,List<Map<String,dynamic>>? history})async{final id='t${++created}';final g=createGate;if(g!=null){return g.future;}return AssistantTaskInfo(taskId:id,status:'ACCEPTED');}
 @override Future<AssistantTaskInfo> cancelTask(String id)async=>AssistantTaskInfo(taskId:id,status:'CANCELLED');
 @override Future<AssistantTaskInfo> getTask(String id) {gets++;if(failGet)throw StateError('temporary offline');return gets==1?pending.future:Future.value(completed(id));}
}
class Sse implements AssistantSseClient {
 final c=StreamController<AssistantEvent>.broadcast();bool empty=false;int subs=0;
 @override Stream<AssistantEvent> subscribe(String id){subs++;return empty?const Stream.empty():c.stream;}
 @override dynamic noSuchMethod(Invocation i)=>super.noSuchMethod(i);
}
Future<void> pump([Duration d=Duration.zero]) async {await Future<void>.delayed(d);for(var i=0;i<5;i++){await Future<void>.delayed(Duration.zero);}}
void main(){
 test('old terminal fallback must not overwrite a new question',()async{
  Get.testMode=true;final api=Api();final sse=Sse();final l=AssistantPanelLogic(chatId:'100-2-9',api:api,sseClient:sse);l.onInit();
  await l.ask('old question');sse.c.add(AssistantEvent.parse('status',jsonEncode({'status':'SUCCEEDED'})));await pump();
  expect(api.gets,1);await l.ask('new question');expect(api.created,2);
  api.pending.complete(api.completed('t1'));await pump();
  print('old fallback: turns=${l.qaTurns.map((t)=>[t.question,t.answer.value,t.done.value]).toList()} phase=${l.phase.value}');
  l.onClose();await sse.c.close();Get.reset();
  expect(l.qaTurns.last.answer.value,isEmpty,reason:'old task result must not become new question answer');
 });
 test('old fallback during new createTask pending must not fill new turn',()async{
  // R0-3：ask() 已建新轮次但 createTask HTTP 未返回时 _task 仍是旧 ID——
  // 旧 fallback 此刻返回会通过旧 taskId 身份检查，把 OLD ANSWER 写进新问题。
  Get.testMode=true;final api=Api();final sse=Sse();final l=AssistantPanelLogic(chatId:'100-2-9',api:api,sseClient:sse);l.onInit();
  await l.ask('old question');sse.c.add(AssistantEvent.parse('status',jsonEncode({'status':'SUCCEEDED'})));await pump();
  expect(api.gets,1); // 旧任务终态回源已发出、尚未返回（pending.future）
  // 新提问：旧 fallback 仍在途 + 新 createTask 被门闸挂起
  api.createGate=Completer<AssistantTaskInfo>();
  final newAsk=l.ask('new question');await pump();
  expect(api.created,2);expect(l.phase.value,AssistantPhase.creating);
  api.pending.complete(api.completed('t1'));await pump(); // 旧 fallback 此刻返回
  print('R0-3 repro: turns=${l.qaTurns.map((t)=>[t.question,t.answer.value,t.done.value]).toList()} phase=${l.phase.value}');
  api.createGate!.complete(AssistantTaskInfo(taskId:'t2',status:'ACCEPTED'));await newAsk;await pump();
  l.onClose();await sse.c.close();Get.reset();
  expect(l.qaTurns.last.answer.value,isEmpty,reason:'fallback resolved while new createTask was pending must not fill the new turn');
  expect(l.qaTurns.last.done.value,isFalse);
  expect(l.qaTurns.last.sufficient.value,isTrue);
 });
 test('inflight poll must respect cancel and new task identity',()async{
  Get.testMode=true;final api=Api();final sse=Sse()..empty=true;final l=AssistantPanelLogic(chatId:'100-2-9',api:api,sseClient:sse);l.onInit();
  await l.ask('old question');await pump();
  await pump(const Duration(milliseconds:800));await pump();
  await pump(const Duration(milliseconds:1600));await pump();
  await pump(const Duration(milliseconds:3200));await pump();
  await pump(const Duration(seconds:8));await pump();expect(api.gets,1);
  await l.cancel();sse.empty=false;await l.ask('new question');expect(api.created,2);
  api.pending.complete(api.completed('t1'));await pump();await pump();
  print('old poll: gets=${api.gets} turns=${l.qaTurns.map((t)=>[t.question,t.answer.value,t.done.value]).toList()} phase=${l.phase.value}');
  l.onClose();await sse.c.close();Get.reset();
  expect(l.qaTurns.last.answer.value,isEmpty,reason:'cancelled task poll response must not overwrite new active turn');
  expect(l.phase.value,AssistantPhase.streaming);
 });
 test('failed terminal fallback must not silently finish with no answer',()async{
  Get.testMode=true;final api=Api()..failGet=true;final sse=Sse();final l=AssistantPanelLogic(chatId:'100-2-9',api:api,sseClient:sse);l.onInit();
  await l.ask('question');sse.c.add(AssistantEvent.parse('status',jsonEncode({'status':'SUCCEEDED'})));await pump();
  print('failed fallback: phase=${l.phase.value},done=${l.qaTurns.last.done.value},answer=${l.qaTurns.last.answer.value},error=${l.errorMessage.value}');
  l.onClose();await sse.c.close();Get.reset();
  expect(l.phase.value==AssistantPhase.done && l.qaTurns.last.answer.value.isEmpty && l.errorMessage.value==null,isFalse);
 });
}
