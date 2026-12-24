import '../../domain/new_script.dart';

const onboardingSampleTitle = '여름이 끝나기 전에';
const onboardingPracticeSpeaker = '민호';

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
    place: '카페',
    time: '낮',
    paragraphs: [
      '(카페 안, 민호와 수아가 마주 보며 앉아 있다.)',
      '민호\t(착잡한 목소리로) 정말 이렇게 끝낼 거야?',
      '수아\t응... 미안...',
      '민호\t우리 좋았잖아, 수아야. 근데 왜... 왜...',
      '(민호가 고개를 떨군다.)',
      '수아\t(무덤덤한 목소리로) 그냥 이 여름이 끝나기 전에 마무리 짓고 싶었어. 미안해.',
      '민호\t(떨리는 목소리로) 더 이상 우리는 없는 거야?',
      '수아\t전부터 생각해 왔던 거야. 미련 없어.',
      '(민호는 조용히 눈물을 흘린다.)',
    ],
  ),
  OnboardingSampleScene(
    place: '민호의 집',
    time: '늦은 밤',
    paragraphs: [
      '(자려던 민호는 전화를 받는다.)',
      '민호\t여보세요?',
      '수아(F)\t자고 있었어?',
      '민호\t아니. 무슨 일이야?',
      '수아(F)\t내일 너희 집에 있는 짐 가지러 가려고.',
      '민호\t...지금 오면 안 돼?',
      '수아(F)\t지금?',
      '민호\t응. 네 얼굴 한 번만 더 보고 싶어서.',
      '(전화기 너머로 잠시 아무 소리도 들리지 않는다.)',
      '수아(F)\t민호야. 내일 갈 때 너 없었으면 좋겠어.',
      '민호\t(애써 담담하게) 알겠어.',
      '수아(F)\t미안해. 잘 자.',
      '(전화가 끊긴다. 민호는 한동안 휴대폰을 내려놓지 못한다.)',
    ],
  ),
  OnboardingSampleScene(
    place: '민호의 집 앞',
    time: '다음 날 오후',
    paragraphs: [
      '(짐을 챙겨 나온 수아가 집으로 돌아오던 민호와 마주친다.)',
      '수아\t...벌써 왔네.',
      '민호\t다 챙겼어?',
      '수아\t응. 정리해 놨더라.',
      '민호\t빠진 거 있으면 말해.',
      '수아\t없어. 고마워.',
      '(수아가 돌아서려 하자 민호가 말을 건다.)',
      '민호\t수아야.',
      '수아\t응?',
      '민호\t밥은 잘 챙겨 먹고.',
      '(수아는 잠시 민호를 바라본다.)',
      '수아\t너도.',
      '(수아가 걸어간다. 민호는 멀어지는 수아를 바라보다 집으로 들어간다.)',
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
