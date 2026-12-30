import 'package:material_ui/material_ui.dart';

import '../gaze/gaze_controller.dart';
import '../gaze/gaze_fsm.dart';

void showGazeSettingsSheet({
  required BuildContext context,
  required GazeController gaze,
  required VoidCallback onChanged,
}) {
  showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    backgroundColor: const Color(0xFF1C1C1E),
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(18)),
    ),
    builder: (ctx) {
      return StatefulBuilder(
        builder: (context, setSheetState) {
          final settings = gaze.settings;
          void updateAndSave(VoidCallback change) {
            setSheetState(change);
            gaze.applySettings();
            settings.save();
            onChanged();
          }

          return SafeArea(
            top: false,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(20, 14, 20, 18),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      const Text(
                        '眼动翻页手感设置',
                        style: TextStyle(
                          fontSize: 16,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      const Spacer(),
                      TextButton(
                        onPressed: () {
                          setSheetState(() => settings.resetGazeDefaults());
                          gaze.applySettings();
                          settings.save();
                          onChanged();
                        },
                        child: const Text('恢复默认'),
                      ),
                    ],
                  ),
                    const SizedBox(height: 6),
                    const Text('视线翻页方向', style: TextStyle(fontSize: 13)),
                    const SizedBox(height: 6),
                    Wrap(
                      spacing: 8,
                      runSpacing: 6,
                      children: [
                        for (final dir in GazeDirection.values)
                          ChoiceChip(
                            label: Text(dir.label),
                            selected: gaze.effectiveDirection == dir,
                            onSelected: (_) => updateAndSave(
                              () => gaze.setDirection(
                                dir,
                                forBook: gaze.directionOverride != null,
                              ),
                            ),
                          ),
                      ],
                    ),
                    const SizedBox(height: 8),
                    _buildSliderRow(
                      context: context,
                      label: '底部停留时长',
                    valueText: '${settings.dwellMs} ms',
                    hint: '看底行多久后出现「向上看翻页」提示',
                    value: settings.dwellMs.toDouble(),
                    min: 200,
                    max: 1000,
                    divisions: 16,
                    onChanged: (v) =>
                        updateAndSave(() => settings.dwellMs = v.round()),
                  ),
                  _buildSliderRow(
                    context: context,
                    label: '底区触发线',
                    valueText: settings.bottomThreshold.toStringAsFixed(2),
                    hint: '数值越大，需看到越靠下才进入待命',
                    value: settings.bottomThreshold,
                    min: 0.64,
                    max: 0.90,
                    divisions: 26,
                    onChanged: (v) =>
                        updateAndSave(() => settings.bottomThreshold = v),
                  ),
                  _buildSliderRow(
                    context: context,
                    label: '顶区翻页线',
                    valueText: settings.topThreshold.toStringAsFixed(2),
                    hint: '数值越小，需抬眼越靠顶才触发翻页',
                    value: settings.topThreshold,
                    min: 0.16,
                    max: 0.45,
                    divisions: 29,
                    onChanged: (v) =>
                        updateAndSave(() => settings.topThreshold = v),
                  ),
                  _buildSliderRow(
                    context: context,
                    label: '翻页冷却时间',
                    valueText:
                        '${(settings.cooldownMs / 1000).toStringAsFixed(1)} s',
                    hint: '翻页后锁定时长，防止连续误翻',
                    value: settings.cooldownMs.toDouble(),
                    min: 500,
                    max: 2500,
                    divisions: 20,
                    onChanged: (v) =>
                        updateAndSave(() => settings.cooldownMs = v.round()),
                  ),
                  const Divider(height: 16, color: Colors.white12),
                  SwitchListTile.adaptive(
                    dense: true,
                    contentPadding: EdgeInsets.zero,
                    title: const Text(
                      '待命轻震动反馈',
                      style: TextStyle(fontSize: 14),
                    ),
                    subtitle: const Text(
                      '提示出现瞬间轻震一下（iPhone 支持）',
                      style: TextStyle(fontSize: 11, color: Colors.white54),
                    ),
                    value: settings.hapticOnArmed,
                    onChanged: (v) =>
                        updateAndSave(() => settings.hapticOnArmed = v),
                  ),
                  SwitchListTile.adaptive(
                    dense: true,
                    contentPadding: EdgeInsets.zero,
                    title: const Text(
                      '换姿势慢速自适应',
                      style: TextStyle(fontSize: 14),
                    ),
                    subtitle: const Text(
                      '后台缓慢修正坐姿/躺姿造成的基准漂移',
                      style: TextStyle(fontSize: 11, color: Colors.white54),
                    ),
                    value: settings.autoAdaptEnabled,
                    onChanged: (v) =>
                        updateAndSave(() => settings.autoAdaptEnabled = v),
                  ),
                  if (gaze.isSupported) ...[
                    const SizedBox(height: 6),
                    Text(
                      '已保存校准基准：顶=${settings.topRawAnchor.toStringAsFixed(2)}  底=${settings.bottomRawAnchor.toStringAsFixed(2)}  左=${settings.leftRawAnchor.toStringAsFixed(2)}  右=${settings.rightRawAnchor.toStringAsFixed(2)}',
                      style: const TextStyle(
                        fontSize: 11,
                        fontFamily: 'monospace',
                        color: Colors.white54,
                      ),
                    ),
                  ],
                ],
              ),
            ),
          );
        },
      );
    },
  );
}

Widget _buildSliderRow({
  required BuildContext context,
  required String label,
  required String valueText,
  required String hint,
  required double value,
  required double min,
  required double max,
  required int divisions,
  required ValueChanged<double> onChanged,
}) {
  return Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Row(
        children: [
          Text(label, style: const TextStyle(fontSize: 13)),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              hint,
              style: const TextStyle(fontSize: 11, color: Colors.white38),
              overflow: TextOverflow.ellipsis,
            ),
          ),
          Text(
            valueText,
            style: const TextStyle(
              fontSize: 12,
              fontFamily: 'monospace',
              color: Colors.tealAccent,
            ),
          ),
        ],
      ),
      SliderTheme(
        data: SliderTheme.of(context).copyWith(
          trackHeight: 2.5,
          thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 7),
          overlayShape: const RoundSliderOverlayShape(overlayRadius: 14),
        ),
        child: Slider(
          value: value.clamp(min, max),
          min: min,
          max: max,
          divisions: divisions,
          onChanged: onChanged,
        ),
      ),
    ],
  );
}
