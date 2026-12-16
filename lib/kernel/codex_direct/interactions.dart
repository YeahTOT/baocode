typedef CodexQuestionOption = ({String label, String description});
typedef CodexQuestion = ({
  String id,
  String header,
  String prompt,
  bool other,
  List<CodexQuestionOption> options,
});

/// Validate the official experimental question shape before presenting it.
/// This chat UI does not collect secrets requested by an agent tool.
List<CodexQuestion>? parseCodexQuestions(Map params) {
  if (params['questions'] case final List rows
      when rows.isNotEmpty && rows.length <= 6) {
    final questions = <CodexQuestion>[];
    final seen = <String>{};
    for (final row in rows) {
      if (row
          case {
            'id': final String id,
            'header': final String header,
            'question': final String prompt,
          }
          when id.isNotEmpty &&
              id.length <= 128 &&
              seen.add(id) &&
              header.length <= 128 &&
              prompt.isNotEmpty &&
              prompt.length <= 2048) {
        final question = row;
        if (question['isSecret'] == true) return null;
        final options = <CodexQuestionOption>[];
        final labels = <String>{};
        if (question['options'] case final List declared) {
          if (declared.length > 12) return null;
          for (final option in declared) {
            if (option
                case {
                  'label': final String label,
                  'description': final String description,
                }
                when label.isNotEmpty &&
                    label.length <= 200 &&
                    description.length <= 1024 &&
                    labels.add(label)) {
              options.add((label: label, description: description));
            } else {
              return null;
            }
          }
        }
        final other = question['isOther'] == true || options.isEmpty;
        questions.add((
          id: id,
          header: header,
          prompt: prompt,
          other: other,
          options: options,
        ));
      } else {
        return null;
      }
    }
    return questions;
  }
  return null;
}

Map<String, Object?> codexQuestionAnswers(
  List<CodexQuestion> questions,
  List<List<String>> picks,
) {
  final answers = <String, Object>{};
  for (var i = 0; i < questions.length && i < picks.length; i++) {
    final question = questions[i];
    for (final candidate in picks[i]) {
      final text = candidate.trim();
      if (text.isNotEmpty &&
          text.length <= 2048 &&
          (question.other ||
              question.options.any((choice) => choice.label == text))) {
        answers[question.id] = {
          'answers': [text],
        };
        break;
      }
    }
  }
  return {'answers': answers};
}
