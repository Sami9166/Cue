import '../../domain/new_script.dart';

const onboardingSampleTitle = '여름이 끝나기 전에';
const onboardingPracticeSpeaker = '민호';
const onboardingSampleMemo = '대답하기 전, 승차권을 한 번 본다.';

class OnboardingSampleScene {
  const OnboardingSampleScene({
    required this.place,
    required this.time,
    required this.paragraphs,
  });

  final String place;
  final String time;
  final List<String> paragraphs;

  String get name => '$place ($time)';
}

const onboardingSampleScenes = <OnboardingSampleScene>[
  OnboardingSampleScene(
    place: '터미널 대합실',
    time: '낮',
    paragraphs: [
      '지아가 승차권을 접는다.',
      '지아\t정말 안 갈 거야?',
      '민호\t표는 한 장만 끊었어.',
      '지아\t그럼 왜 여기까지 왔는데.',
      '민호는 지아의 가방을 의자 위에 올려놓는다.',
      '민호\t이거, 혼자 들기 무거워 보여서.',
      '지아\t집에서 여기까지 삼십 분이야.',
      '민호\t알아.',
      '안내 방송이 나온다. 지아가 시계를 본다.',
      '지아\t십 분 남았네.',
    ],
  ),
  OnboardingSampleScene(
    place: '터미널 승강장',
    time: '낮',
    paragraphs: [
      '버스 옆 짐칸이 열려 있다. 민호가 가방을 넣는다.',
      '지아\t이제 줘.',
      '민호\t뭘.',
      '지아\t아까부터 주머니에 넣고 있는 거.',
      '민호가 작은 일회용 카메라를 꺼낸다.',
      '민호\t두 장 남았어.',
      '지아\t한 장은?',
      '민호\t바다 찍고.',
      '지아\t나머지는?',
      '민호\t네가 알아서 찍어.',
      '지아가 카메라를 받는다. 버스 문이 열린다.',
    ],
  ),
  OnboardingSampleScene(
    place: '방파제',
    time: '해 질 녘',
    paragraphs: [
      '지아가 방파제 끝에 앉아 있다. 바다를 향해 카메라를 든다.',
      '셔터 소리. 지아는 카메라를 무릎에 내려놓고 전화를 건다.',
      '민호(F)\t도착했어?',
      '지아\t응. 바다 찍었어.',
      '민호(F)\t잘 나왔겠네.',
      '지아\t한 장은 남겨둘게.',
      '전화기 너머로 버스 안내 방송이 들린다.',
      '지아\t너 아직 거기야?',
      '민호(F)\t(잠시 후) 다음 차는 여섯 시래.',
      '지아가 시간을 확인한다. 카메라를 가방 안에 넣는다.',
      '지아\t그럼 천천히 와.',
    ],
  ),
];

NewScript createOnboardingSampleScript() {
  final paragraphs = <String>[];
  final scenes = <NewScene>[];
  for (final scene in onboardingSampleScenes) {
    scenes.add(NewScene(name: scene.name, startIndex: paragraphs.length));
    paragraphs.addAll(scene.paragraphs);
  }
  return NewScript(
    title: onboardingSampleTitle,
    sourceName: '$onboardingSampleTitle.txt',
    sourceFormat: 'txt',
    paragraphs: paragraphs,
    scenes: scenes,
  );
}
