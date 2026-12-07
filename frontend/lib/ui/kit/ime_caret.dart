// 한글 조합 중 커서 숨김(R-41 F2) — 앱의 글 입력 칸이 모두 쓰는 공용 경로.
//
// Windows 엔진은 조합 중 selection을 `composing 시작 + GCS_CURSORPOS`로 보내고, 한국어 IME는 그 값이 0이라 커서가 조합
// 중인 글자 앞에 그려진다. 규칙(`almanac/design/section-template-studio.md` 계정명 입력):
// - 플랫폼 IME가 소유한 `text` · `selection` · `composing`은 조합 중 절대 고치지 않는다. 여기서는 값을 관찰만 한다.
// - composing 범위가 살아 있는 동안 `showCursor: false`, 확정되어 범위가 비면 다시 `true`다.
// 칸은 [ImeCaretGuard]의 builder가 받은 `showCursor`를 `TextField` · `TextFormField`에 그대로 넘긴다.
// controller가 없는 칸(검색 · 대화상자)은 [ImeCaretGuard]가 controller를 만들어 갖고 있다가 함께 버린다.
import 'package:flutter/widgets.dart';

/// [value]가 IME 조합 중인가(composing 범위가 비어 있지 않다).
bool imeComposing(TextEditingValue value) =>
    value.composing.isValid && !value.composing.isCollapsed;

/// [ImeCaretGuard]가 칸을 그리는 함수. [showCursor]는 조합 중 false다.
typedef ImeCaretFieldBuilder =
    Widget Function(
      BuildContext context,
      TextEditingController controller,
      bool showCursor,
    );

/// 글 입력 칸 하나를 감싸 조합 중 커서를 숨긴다. 값은 쓰지 않는다.
///
/// [controller]가 있으면 그것을 관찰하고, 없으면 [initialText]로 만든 controller를 이 위젯이 갖는다(칸이 사라지면 버린다).
class ImeCaretGuard extends StatefulWidget {
  const ImeCaretGuard({
    super.key,
    this.controller,
    this.initialText = '',
    required this.builder,
  });

  final TextEditingController? controller;

  /// [controller]가 없을 때 만드는 controller의 처음 글자.
  final String initialText;
  final ImeCaretFieldBuilder builder;

  @override
  State<ImeCaretGuard> createState() => _ImeCaretGuardState();
}

class _ImeCaretGuardState extends State<ImeCaretGuard> {
  TextEditingController? _owned;

  TextEditingController get _controller =>
      widget.controller ??
      (_owned ??= TextEditingController(text: widget.initialText));

  @override
  void didUpdateWidget(ImeCaretGuard oldWidget) {
    super.didUpdateWidget(oldWidget);
    final owned = _owned;
    if (widget.controller != null && owned != null) {
      // 칸이 아직 옛 controller를 들고 있을 수 있어 이 프레임 뒤에 버린다.
      _owned = null;
      WidgetsBinding.instance.addPostFrameCallback((_) => owned.dispose());
    }
  }

  @override
  void dispose() {
    _owned?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final controller = _controller;
    return ValueListenableBuilder<TextEditingValue>(
      valueListenable: controller,
      builder: (context, value, _) =>
          widget.builder(context, controller, !imeComposing(value)),
    );
  }
}
