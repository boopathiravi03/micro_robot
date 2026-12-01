import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../models/present_model.dart';
import '../models/servo_model.dart';
import '../providers/robot_provider.dart';
import '../services/esp32_service.dart';
import '../services/present_service.dart';

const Color presetPanel = Color(0xFF151F30);
const Color presetBlue = Color(0xFF38BDF8);
const Color presetMuted = Color(0xFF94A3B8);

class PresetsScreen extends StatelessWidget {
  const PresetsScreen({super.key});

  String _formatDuration(int ms) {
    if (ms < 1000) return '${ms}ms';
    return '${(ms / 1000).toStringAsFixed(1)}s';
  }

  Future<void> _showRenameDialog(
    BuildContext context,
    PresentService presentService,
    RobotPresent present,
  ) async {
    final savedName = await showDialog<String>(
      context: context,
      builder: (_) => _RenamePresentDialog(initialName: present.name),
    );
    if (savedName == null || !context.mounted) return;
    final ok = await presentService.renamePresent(present.id, savedName);
    if (ok && context.mounted) {
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(SnackBar(content: Text('Renamed to $savedName')));
    }
  }

  Future<void> _confirmDelete(
    BuildContext context,
    PresentService presentService,
    RobotPresent present,
  ) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        backgroundColor: presetPanel,
        title: const Text('Delete PRESENT?'),
        content: Text('Delete "${present.name}"?'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: const Text('CANCEL'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, true),
            child: const Text(
              'DELETE',
              style: TextStyle(color: Colors.redAccent),
            ),
          ),
        ],
      ),
    );

    if (confirmed == true && context.mounted) {
      await presentService.deletePresent(present.id);
    }
  }

  Future<void> _showPlayOptionsDialog(
    BuildContext context,
    PresentService presentService,
    RobotProvider robot,
    Esp32Service esp32,
    RobotPresent present,
  ) async {
    final choice = await showDialog<_PlaybackChoice>(
      context: context,
      builder: (_) => _PlaybackOptionsDialog(present: present),
    );

    if (choice == null || !context.mounted) return;

    final started = await presentService.startExecution(
      present: present,
      robot: robot,
      esp32: esp32,
      repeatMode: choice.mode,
      repeatCount: choice.repeatCount,
    );

    if (!context.mounted) return;

    final message = presentService.executionMessage;
    if (!started && message != null) {
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(
          SnackBar(
            content: Text(message),
            backgroundColor: Colors.red.shade800,
          ),
        );
    }
  }

  Future<void> _applyBuiltInPreset(
    BuildContext context,
    RobotProvider robot,
    Esp32Service esp32,
    PresentService presentService,
    RobotPreset preset,
  ) async {
    if (esp32.selfTestActive) {
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(
          const SnackBar(
            content: Text('Presets locked while startup self-test is active.'),
          ),
        );
      return;
    }

    if (presentService.isExecuting || presentService.isRecording) {
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(
          const SnackBar(
            content: Text(
              'Stop active PRESENT recording/playback before applying a position.',
            ),
          ),
        );
      return;
    }

    if (robot.emergencyStopped) {
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(
          const SnackBar(
            content: Text('Emergency Stop is active. Controls are locked.'),
          ),
        );
      return;
    }

    if (!robot.canUsePresets) {
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(
          const SnackBar(
            content: Text(
              'Switch to Preset Mode or Demo Mode in Settings to apply positions.',
            ),
          ),
        );
      return;
    }

    if (!preset.isWithinProfiles(robot.servoProfiles)) {
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(
          const SnackBar(
            content: Text('Preset angles exceed calibrated joint limits.'),
          ),
        );
      return;
    }

    if (robot.isDemoMode) {
      robot.applyPreset(preset);
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(
          SnackBar(
            content: Text('${preset.name} simulated locally (Demo Mode).'),
          ),
        );
      return;
    }

    if (!esp32.connected) {
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(
          const SnackBar(
            content: Text('Connect ESP32 in Settings before physical presets.'),
          ),
        );
      return;
    }

    if (!robot.isFullyCalibrated) {
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(
          SnackBar(
            content: Text(
              'Complete 4/4 actuator calibration first (${robot.calibratedJointCount}/4).',
            ),
          ),
        );
      return;
    }

    const jointOrder = ['Base', 'Shoulder', 'Elbow'];
    for (final jointKey in jointOrder) {
      final angle = preset.angles[jointKey];
      final profile = robot.profileFor(jointKey);
      if (angle == null || profile == null) continue;
      final res = await esp32.sendCommand({
        'type': 'servo',
        'motor': profile.motorId,
        'servo': jointKey,
        'angle': angle.round(),
        'speed': 50,
      });
      if (!res.success || robot.emergencyStopped) {
        if (context.mounted) {
          showCommandFeedback(context, res);
        }
        return;
      }
      robot.updateAngle(jointKey, angle);
    }

    final gripperRes = await esp32.sendCommand({
      'type': 'gripper',
      'actuator': 'G1',
      'action': preset.gripperState.label,
      'open': preset.gripperState == GripperIntent.open,
    });
    if (!gripperRes.success || robot.emergencyStopped) {
      if (context.mounted) {
        showCommandFeedback(context, gripperRes);
      }
      return;
    }
    robot.setGripperIntent(preset.gripperState);

    if (context.mounted) {
      showCommandFeedback(
        context,
        CommandResult(
          success: true,
          accepted: gripperRes.accepted,
          executed: gripperRes.executed,
          dryRun: gripperRes.dryRun,
          message: '${preset.name} sent to ESP32.',
        ),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final presentService = context.watch<PresentService>();
    final robot = context.watch<RobotProvider>();
    final esp32 = context.watch<Esp32Service>();
    final presents = presentService.presents;

    return SafeArea(
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(20),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text(
              'SAVED PRESENTS',
              style: TextStyle(
                fontSize: 24,
                fontWeight: FontWeight.bold,
                letterSpacing: 1.2,
              ),
            ),
            const SizedBox(height: 6),
            const Text(
              'Manage and execute recorded PRESENT sequences',
              style: TextStyle(color: presetMuted),
            ),
            const SizedBox(height: 16),

            // Mode / safety notice
            Container(
              padding: const EdgeInsets.all(14),
              decoration: BoxDecoration(
                color: presetPanel,
                borderRadius: BorderRadius.circular(14),
                border: Border.all(color: Colors.white10),
              ),
              child: Row(
                children: [
                  Icon(
                    robot.isDemoMode
                        ? Icons.play_circle_outline
                        : esp32.connected
                        ? Icons.wifi
                        : Icons.wifi_off,
                    color: robot.isDemoMode
                        ? presetBlue
                        : esp32.connected
                        ? Colors.greenAccent
                        : Colors.orange,
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      robot.isDemoMode
                          ? 'Demo Mode: playback runs locally in simulation only.'
                          : esp32.connected
                          ? 'ESP32 connected (${robot.calibratedJointCount}/4 calibrated).'
                          : 'ESP32 offline. Connect in Settings before hardware execution.',
                      style: const TextStyle(fontSize: 12),
                    ),
                  ),
                ],
              ),
            ),

            // Active execution banner
            if (presentService.isExecuting) ...[
              const SizedBox(height: 14),
              Container(
                padding: const EdgeInsets.all(14),
                decoration: BoxDecoration(
                  color: presetBlue.withValues(alpha: 0.12),
                  borderRadius: BorderRadius.circular(14),
                  border: Border.all(color: presetBlue.withValues(alpha: 0.5)),
                ),
                child: Row(
                  children: [
                    const SizedBox(
                      width: 18,
                      height: 18,
                      child: CircularProgressIndicator(
                        strokeWidth: 2,
                        color: presetBlue,
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            presentService.totalCycles == null
                                ? 'Cycle ${presentService.currentCycle} (Continuous)'
                                : 'Cycle ${presentService.currentCycle} / ${presentService.totalCycles}',
                            style: const TextStyle(
                              fontWeight: FontWeight.bold,
                              color: presetBlue,
                              fontSize: 13,
                            ),
                          ),
                          if (presentService.executionMessage != null)
                            Text(
                              presentService.executionMessage!,
                              style: const TextStyle(
                                color: Colors.white70,
                                fontSize: 11,
                              ),
                            ),
                        ],
                      ),
                    ),
                    ElevatedButton.icon(
                      key: const ValueKey('stop_present_button'),
                      onPressed: presentService.stopExecution,
                      style: ElevatedButton.styleFrom(
                        backgroundColor: Colors.red.shade700,
                        foregroundColor: Colors.white,
                      ),
                      icon: const Icon(Icons.stop, size: 16),
                      label: const Text('STOP PRESENT'),
                    ),
                  ],
                ),
              ),
            ] else if (presentService.executionMessage != null) ...[
              const SizedBox(height: 14),
              Container(
                width: double.infinity,
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: presentService.lastExecutionError
                      ? Colors.red.withValues(alpha: 0.12)
                      : presetPanel,
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(
                    color: presentService.lastExecutionError
                        ? Colors.redAccent.withValues(alpha: 0.4)
                        : Colors.white10,
                  ),
                ),
                child: Text(
                  presentService.executionMessage!,
                  style: TextStyle(
                    fontSize: 12,
                    color: presentService.lastExecutionError
                        ? Colors.redAccent
                        : Colors.white70,
                  ),
                ),
              ),
            ],

            const SizedBox(height: 20),

            if (presents.isEmpty)
              Container(
                width: double.infinity,
                padding: const EdgeInsets.all(28),
                decoration: BoxDecoration(
                  color: presetPanel,
                  borderRadius: BorderRadius.circular(16),
                  border: Border.all(color: Colors.white10),
                ),
                child: const Column(
                  children: [
                    Icon(
                      Icons.radio_button_checked,
                      size: 40,
                      color: Colors.white38,
                    ),
                    SizedBox(height: 12),
                    Text(
                      'No saved PRESENT recordings yet',
                      style: TextStyle(
                        color: Colors.white70,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                    SizedBox(height: 6),
                    Text(
                      'Open Control and tap PRESENT to record a movement sequence.',
                      textAlign: TextAlign.center,
                      style: TextStyle(color: presetMuted, fontSize: 12),
                    ),
                  ],
                ),
              )
            else
              ...presents.map((present) {
                return Container(
                  margin: const EdgeInsets.only(bottom: 12),
                  padding: const EdgeInsets.all(16),
                  decoration: BoxDecoration(
                    color: presetPanel,
                    borderRadius: BorderRadius.circular(16),
                    border: Border.all(color: Colors.white10),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Container(
                            padding: const EdgeInsets.all(10),
                            decoration: BoxDecoration(
                              color: presetBlue.withValues(alpha: 0.12),
                              borderRadius: BorderRadius.circular(12),
                            ),
                            child: const Icon(
                              Icons.play_circle_outline,
                              color: presetBlue,
                            ),
                          ),
                          const SizedBox(width: 12),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  present.name,
                                  style: const TextStyle(
                                    fontWeight: FontWeight.bold,
                                    fontSize: 16,
                                  ),
                                ),
                                const SizedBox(height: 4),
                                Text(
                                  '${_formatDuration(present.totalDurationMs)} · ${present.commands.length} commands',
                                  style: const TextStyle(
                                    color: presetMuted,
                                    fontSize: 12,
                                  ),
                                ),
                              ],
                            ),
                          ),
                          Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 8,
                              vertical: 3,
                            ),
                            decoration: BoxDecoration(
                              color:
                                  (present.isDemoRecording
                                          ? presetBlue
                                          : Colors.greenAccent)
                                      .withValues(alpha: 0.14),
                              borderRadius: BorderRadius.circular(8),
                            ),
                            child: Text(
                              present.isDemoRecording ? 'DEMO' : 'MANUAL',
                              style: TextStyle(
                                color: present.isDemoRecording
                                    ? presetBlue
                                    : Colors.greenAccent,
                                fontSize: 10,
                                fontWeight: FontWeight.bold,
                              ),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 12),
                      Row(
                        children: [
                          Expanded(
                            child: ElevatedButton.icon(
                              onPressed: presentService.isExecuting
                                  ? null
                                  : () => _showPlayOptionsDialog(
                                      context,
                                      presentService,
                                      robot,
                                      esp32,
                                      present,
                                    ),
                              style: ElevatedButton.styleFrom(
                                backgroundColor: presetBlue.withValues(
                                  alpha: 0.2,
                                ),
                                foregroundColor: presetBlue,
                              ),
                              icon: const Icon(Icons.play_arrow, size: 18),
                              label: const Text('PLAY'),
                            ),
                          ),
                          const SizedBox(width: 8),
                          OutlinedButton(
                            onPressed: presentService.isExecuting
                                ? null
                                : () => _showRenameDialog(
                                    context,
                                    presentService,
                                    present,
                                  ),
                            child: const Text('RENAME'),
                          ),
                          const SizedBox(width: 8),
                          IconButton(
                            onPressed: () => _confirmDelete(
                              context,
                              presentService,
                              present,
                            ),
                            icon: const Icon(
                              Icons.delete_outline,
                              color: Colors.redAccent,
                            ),
                            tooltip: 'DELETE',
                          ),
                        ],
                      ),
                    ],
                  ),
                );
              }),

            const SizedBox(height: 24),
            const Text(
              'BUILT-IN POSITIONS',
              style: TextStyle(
                color: presetBlue,
                fontSize: 13,
                fontWeight: FontWeight.bold,
                letterSpacing: 1.4,
              ),
            ),
            const SizedBox(height: 10),
            ...robot.builtInPresets.map((preset) {
              return Container(
                margin: const EdgeInsets.only(bottom: 10),
                padding: const EdgeInsets.symmetric(
                  horizontal: 14,
                  vertical: 12,
                ),
                decoration: BoxDecoration(
                  color: presetPanel,
                  borderRadius: BorderRadius.circular(14),
                  border: Border.all(color: Colors.white10),
                ),
                child: Row(
                  children: [
                    const Icon(
                      Icons.bookmark_outline,
                      color: presetBlue,
                      size: 20,
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            preset.name,
                            style: const TextStyle(
                              fontWeight: FontWeight.bold,
                              fontSize: 14,
                            ),
                          ),
                          const SizedBox(height: 3),
                          Text(
                            'J1 ${preset.angles['Base']?.round() ?? 90}° · J2 ${preset.angles['Shoulder']?.round() ?? 90}° · J3 ${preset.angles['Elbow']?.round() ?? 90}° · G1 ${preset.gripperState.label}',
                            style: const TextStyle(
                              color: presetMuted,
                              fontSize: 11,
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(width: 8),
                    OutlinedButton(
                      key: ValueKey('apply_builtin_${preset.id}'),
                      onPressed: presentService.isExecuting
                          ? null
                          : () => _applyBuiltInPreset(
                              context,
                              robot,
                              esp32,
                              presentService,
                              preset,
                            ),
                      child: const Text('APPLY'),
                    ),
                  ],
                ),
              );
            }),
          ],
        ),
      ),
    );
  }
}

class _PlaybackChoice {
  final PresentRepeatMode mode;
  final int repeatCount;

  const _PlaybackChoice({required this.mode, this.repeatCount = 1});
}

class _PlaybackOptionsDialog extends StatefulWidget {
  final RobotPresent present;

  const _PlaybackOptionsDialog({required this.present});

  @override
  State<_PlaybackOptionsDialog> createState() => _PlaybackOptionsDialogState();
}

class _PlaybackOptionsDialogState extends State<_PlaybackOptionsDialog> {
  PresentRepeatMode _mode = PresentRepeatMode.playOnce;
  final TextEditingController _countController = TextEditingController(
    text: '2',
  );
  String? _errorText;

  @override
  void dispose() {
    _countController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      backgroundColor: presetPanel,
      title: Text(widget.present.name),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          for (final mode in PresentRepeatMode.values)
            ListTile(
              contentPadding: EdgeInsets.zero,
              dense: true,
              leading: Icon(
                _mode == mode
                    ? Icons.radio_button_checked
                    : Icons.radio_button_unchecked,
                color: _mode == mode ? presetBlue : presetMuted,
              ),
              title: Text(mode.label),
              onTap: () {
                setState(() {
                  _mode = mode;
                  _errorText = null;
                });
              },
            ),
          if (_mode == PresentRepeatMode.repeatN) ...[
            const SizedBox(height: 8),
            TextField(
              key: const ValueKey('repeat_count_field'),
              controller: _countController,
              keyboardType: TextInputType.number,
              decoration: InputDecoration(
                labelText: 'Repeat Count',
                errorText: _errorText,
              ),
            ),
          ],
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('CANCEL'),
        ),
        ElevatedButton(
          key: const ValueKey('start_present_button'),
          onPressed: () {
            int count = 1;
            if (_mode == PresentRepeatMode.repeatN) {
              final parsed = int.tryParse(_countController.text.trim());
              if (parsed == null || parsed < 1) {
                setState(() => _errorText = 'Enter a count >= 1');
                return;
              }
              count = parsed;
            }
            Navigator.pop(
              context,
              _PlaybackChoice(mode: _mode, repeatCount: count),
            );
          },
          child: const Text('START PRESENT'),
        ),
      ],
    );
  }
}

class _RenamePresentDialog extends StatefulWidget {
  final String initialName;

  const _RenamePresentDialog({required this.initialName});

  @override
  State<_RenamePresentDialog> createState() => _RenamePresentDialogState();
}

class _RenamePresentDialogState extends State<_RenamePresentDialog> {
  late final TextEditingController _controller;
  String? _errorText;

  @override
  void initState() {
    super.initState();
    _controller = TextEditingController(text: widget.initialName);
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      backgroundColor: presetPanel,
      title: const Text('RENAME PRESENT'),
      content: TextField(
        key: const ValueKey('rename_present_field'),
        controller: _controller,
        autofocus: true,
        maxLength: 32,
        decoration: InputDecoration(
          labelText: 'Present Name',
          errorText: _errorText,
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('CANCEL'),
        ),
        ElevatedButton(
          onPressed: () {
            final value = _controller.text.trim();
            if (value.isEmpty) {
              setState(() => _errorText = 'Enter a present name');
              return;
            }
            Navigator.pop(context, value);
          },
          child: const Text('SAVE'),
        ),
      ],
    );
  }
}
