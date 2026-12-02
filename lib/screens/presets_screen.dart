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

class PresetsScreen extends StatefulWidget {
  const PresetsScreen({super.key});

  @override
  State<PresetsScreen> createState() => _PresetsScreenState();
}

class _PresetsScreenState extends State<PresetsScreen> {
  bool _runningSequence = false;
  bool _stopSequenceRequested = false;
  String? _activeSequenceName;

  @override
  void deactivate() {
    _stopSequenceRequested = true;
    super.deactivate();
  }

  @override
  void dispose() {
    _stopSequenceRequested = true;
    super.dispose();
  }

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

  Future<void> _stopAllSequences(
    BuildContext context,
    RobotProvider robot,
    Esp32Service esp32,
    PresentService presentService,
  ) async {
    _stopSequenceRequested = true;
    presentService.stopExecution();
    robot.stopAllMotorsLocal();
    if (!robot.isDemoMode && esp32.connected) {
      final res = await esp32.sendStopAll();
      if (context.mounted) {
        showCommandFeedback(context, res);
      }
    } else if (context.mounted) {
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(
          const SnackBar(content: Text('All sequences and motors stopped.')),
        );
    }
  }

  Future<void> _applyTimedPreset(
    BuildContext context,
    RobotProvider robot,
    Esp32Service esp32,
    PresentService presentService,
    RobotPreset preset,
  ) async {
    if (_runningSequence) return;

    if (esp32.selfTestActive) {
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(
          const SnackBar(
            content: Text(
              'Sequences locked while startup self-test is active.',
            ),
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
              'Stop active PRESENT recording/playback before running a sequence.',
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
              'Switch to Preset Mode or Demo Mode in Settings to run sequences.',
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
            content: Text(
              'Sequence contains invalid speed or duration limits.',
            ),
          ),
        );
      return;
    }

    if (!robot.isDemoMode && !esp32.connected) {
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(
          const SnackBar(
            content: Text(
              'Connect ESP32 in Settings before running hardware sequences.',
            ),
          ),
        );
      return;
    }

    setState(() {
      _runningSequence = true;
      _stopSequenceRequested = false;
      _activeSequenceName = preset.name;
    });

    try {
      for (final step in preset.steps) {
        if (_stopSequenceRequested ||
            robot.emergencyStopped ||
            (!robot.isDemoMode && !esp32.connected)) {
          break;
        }

        if (step.gripperAction != null) {
          final intent = step.gripperAction == 'open'
              ? GripperIntent.open
              : step.gripperAction == 'close'
              ? GripperIntent.close
              : GripperIntent.stop;
          if (!robot.isDemoMode) {
            final res = await esp32.sendGripperCommand(
              action: step.gripperAction!,
            );
            if (!res.success || robot.emergencyStopped) {
              if (context.mounted) showCommandFeedback(context, res);
              return;
            }
          }
          robot.setGripperIntent(intent, durationMs: step.durationMs);
          await Future<void>.delayed(Duration(milliseconds: step.durationMs));
        } else {
          if (!robot.isDemoMode) {
            final res = await esp32.sendMotorSpeedCommand(
              motorId: step.motorId,
              jointKey: step.jointKey,
              direction: step.direction,
              speedPercent: step.speedPercent,
              durationMs: step.durationMs,
            );
            if (!res.success || robot.emergencyStopped) {
              if (context.mounted) showCommandFeedback(context, res);
              return;
            }
          }
          robot.updateMotorState(
            step.jointKey,
            direction: step.direction,
            speedPercent: step.speedPercent.toDouble(),
            isRunning: step.direction != MotorDirection.stop,
            commandDuration: Duration(milliseconds: step.durationMs),
          );

          await Future<void>.delayed(Duration(milliseconds: step.durationMs));

          if (!robot.isDemoMode && esp32.connected && !robot.emergencyStopped) {
            await esp32.sendMotorSpeedCommand(
              motorId: step.motorId,
              jointKey: step.jointKey,
              direction: MotorDirection.stop,
              speedPercent: 0,
            );
          }
          robot.updateMotorState(
            step.jointKey,
            direction: MotorDirection.stop,
            speedPercent: 0.0,
            isRunning: false,
          );
        }
      }

      if (context.mounted) {
        ScaffoldMessenger.of(context)
          ..hideCurrentSnackBar()
          ..showSnackBar(
            SnackBar(
              content: Text(
                _stopSequenceRequested
                    ? '${preset.name} stopped.'
                    : robot.isDemoMode
                    ? '${preset.name} simulated (Demo Mode).'
                    : '${preset.name} completed.',
              ),
            ),
          );
      }
    } finally {
      robot.stopAllMotorsLocal();
      if (mounted) {
        setState(() {
          _runningSequence = false;
          _stopSequenceRequested = false;
          _activeSequenceName = null;
        });
      }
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
                          ? 'ESP32 connected · 360° Continuous Timed Sequences'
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
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                const Text(
                  'TIMED SEQUENCES',
                  style: TextStyle(
                    color: presetBlue,
                    fontSize: 13,
                    fontWeight: FontWeight.bold,
                    letterSpacing: 1.4,
                  ),
                ),
                ElevatedButton.icon(
                  key: const ValueKey('presets_stop_all_button'),
                  onPressed: () =>
                      _stopAllSequences(context, robot, esp32, presentService),
                  style: ElevatedButton.styleFrom(
                    backgroundColor: Colors.orange.shade800,
                    foregroundColor: Colors.white,
                    padding: const EdgeInsets.symmetric(
                      horizontal: 12,
                      vertical: 8,
                    ),
                  ),
                  icon: const Icon(Icons.stop_circle_outlined, size: 16),
                  label: const Text('STOP ALL', style: TextStyle(fontSize: 11)),
                ),
              ],
            ),
            if (_runningSequence && _activeSequenceName != null) ...[
              const SizedBox(height: 8),
              Text(
                'Running sequence: $_activeSequenceName...',
                style: const TextStyle(color: presetBlue, fontSize: 12),
              ),
            ],
            const SizedBox(height: 10),
            ...robot.allPresets.map((preset) {
              final desc = preset.description.isNotEmpty
                  ? preset.description
                  : preset.steps.map((s) => s.summary).join(' · ');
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
                      Icons.timer_outlined,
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
                            desc,
                            style: const TextStyle(
                              color: presetMuted,
                              fontSize: 11,
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(width: 8),
                    if (preset.isCustom)
                      IconButton(
                        onPressed: () => robot.deleteCustomPreset(preset.id),
                        icon: const Icon(
                          Icons.delete_outline,
                          color: Colors.redAccent,
                          size: 18,
                        ),
                      ),
                    OutlinedButton(
                      key: ValueKey('apply_builtin_${preset.id}'),
                      onPressed: presentService.isExecuting || _runningSequence
                          ? null
                          : () => _applyTimedPreset(
                              context,
                              robot,
                              esp32,
                              presentService,
                              preset,
                            ),
                      child: const Text('RUN'),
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
