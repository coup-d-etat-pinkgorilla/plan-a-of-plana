// MN1: 타이틀 오른쪽 위의 첫 이관 안내 패널(CM 2026-10-24 17:40 문장 2개 + 확인 하나, 승인 대화 없음).
import 'package:flutter/material.dart';

import '../../app/theme.dart';
import '../../services/first_migration_notice.dart';
import '../kit/buttons.dart';

/// 패널 최대 폭(1280×720에서도 로고 띠 위 빈 자리에 들어간다).
const firstMigrationNoticeMaxWidth = 440.0;

class FirstMigrationNoticePanel extends StatelessWidget {
  const FirstMigrationNoticePanel({super.key, required this.onConfirm});

  final VoidCallback onConfirm;

  @override
  Widget build(BuildContext context) => ConstrainedBox(
    constraints: const BoxConstraints(maxWidth: firstMigrationNoticeMaxWidth),
    child: Material(
      key: const ValueKey('first-migration-notice'),
      color: AppColors.surface.withValues(alpha: 0.94),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(AppRadii.control),
        side: const BorderSide(color: AppColors.outline),
      ),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 14, 16, 14),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            for (final (index, line) in firstMigrationNoticeLines.indexed)
              Padding(
                padding: EdgeInsets.only(top: index == 0 ? 0 : 6),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Padding(
                      padding: EdgeInsets.only(top: 2, right: 8),
                      child: Icon(
                        Icons.info_outline,
                        size: 14,
                        color: AppColors.primary,
                      ),
                    ),
                    Expanded(
                      child: Text(
                        line,
                        key: ValueKey('first-migration-notice-line-$index'),
                        maxLines: 3,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          color: AppColors.textSecondary,
                          fontSize: AppType.bodySize,
                          height: 1.4,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            const SizedBox(height: 12),
            Align(
              alignment: Alignment.centerRight,
              child: TonalButton(
                key: const ValueKey('first-migration-notice-confirm'),
                label: '확인',
                variant: TonalButtonVariant.primary,
                onPressed: onConfirm,
              ),
            ),
          ],
        ),
      ),
    ),
  );
}
