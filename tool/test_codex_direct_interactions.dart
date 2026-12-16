// ignore_for_file: avoid_relative_lib_imports
import '../lib/kernel/codex_direct/interactions.dart';

void main() {
  final request = {
    'questions': [
      {
        'id': 'target',
        'header': 'Target',
        'question': 'Which project?',
        'isOther': false,
        'options': [
          {'label': 'A', 'description': 'First'},
        ],
      },
      {
        'id': 'reason',
        'header': 'Reason',
        'question': 'Why?',
        'isOther': true,
        'options': [],
      },
    ],
  };
  final questions = parseCodexQuestions(request);
  if (questions == null ||
      questions.length != 2 ||
      questions[0].other ||
      !questions[1].other ||
      questions[0].options.single.label != 'A') {
    throw StateError('Native question choices are invalid.');
  }
  final answer = codexQuestionAnswers(questions, [
    ['A'],
    ['Because'],
  ]);
  if (((answer['answers'] as Map)['target'] as Map)['answers'][0] != 'A' ||
      ((answer['answers'] as Map)['reason'] as Map)['answers'][0] !=
          'Because') {
    throw StateError('Answers were not linked by the official question IDs.');
  }
  final rejected = codexQuestionAnswers(questions, [
    ['something else'],
    ['Valid'],
  ]);
  if ((rejected['answers'] as Map).containsKey('target')) {
    throw StateError('An unofficial pick bypassed the allowed choices.');
  }
  if (parseCodexQuestions({
        'questions': [
          {
            'id': 'secret',
            'header': 'Secret',
            'question': 'Key?',
            'isSecret': true,
            'isOther': true,
          },
        ],
      }) !=
      null) {
    throw StateError('This interface must not solicit secret input.');
  }
}
