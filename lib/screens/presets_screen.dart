import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../models/servo_model.dart';
import '../providers/robot_provider.dart';
import '../services/esp32_service.dart';

const Color presetPanel = Color(0xFF151F30);
const Color presetBlue = Color(0xFF38BDF8);

class PresetsScreen extends StatelessWidget {
  const PresetsScreen({super.key});

  Future<void> _showSaveDialog(BuildContext context) async {
    final controller = TextEditingController();

    final name = await showDialog<String>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        backgroundColor: presetPanel,
        title: const Text('Save Custom Position'),
        content: TextField(
          controller: controller,
          autofocus: true,
          maxLength: 24,
          decoration: const InputDecoration(hintText: 'Enter preset name'),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext),
            child: const Text('Cancel'),
          ),
          ElevatedButton(
            onPressed: () {
              final value = controller.text.trim();
              if (value.isNotEmpty) {
                Navigator.pop(dialogContext, value);
              }
            },
            child: const Text('Save'),
          ),
        ],
      ),
    );

    controller.dispose();

    if (name == null || !context.mounted) return;

    await context.read<RobotProvider>().saveCustomPreset(name);

    if (!context.mounted) return;

    ScaffoldMessenger.of(
      context,
    ).showSnackBar(SnackBar(content: Text('$name saved successfully')));
  }

  Future<void> _confirmDelete(BuildContext context, RobotPreset preset) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        backgroundColor: presetPanel,
        title: const Text('Delete Preset?'),
        content: Text('Delete "${preset.name}"?'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: const Text('Cancel'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, true),
            child: const Text(
              'Delete',
              style: TextStyle(color: Colors.redAccent),
            ),
          ),
        ],
      ),
    );

    if (confirmed == true && context.mounted) {
      await context.read<RobotProvider>().deleteCustomPreset(preset.id);
    }
  }

  void _showUnavailableMessage(BuildContext context, RobotProvider robot) {
    final message = robot.emergencyStopped
        ? 'Controls are locked by Emergency Stop. Resume controls on the Control screen.'
        : 'Preset actions are disabled in Manual Mode. Switch to Preset or Demo Mode in Settings.';

    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(message)));
  }

  Future<void> _applyPreset(
    BuildContext context,
    RobotProvider robot,
    Esp32Service esp32,
    RobotPreset preset,
  ) async {
    if (!robot.canUsePresets) return;

    if (robot.isDemoMode) {
      robot.applyPreset(preset);
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(
          SnackBar(content: Text('${preset.name} applied (Demo Mode)')),
        );
      return;
    }

    if (!esp32.connected) {
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(
          const SnackBar(
            content: Text(
              'ESP32 not connected. Connect in Settings before applying preset to hardware.',
            ),
          ),
        );
      return;
    }

    if (!robot.isFullyCalibrated) {
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(
          const SnackBar(
            content: Text(
              'Calibration required for all 5 joints before sending presets to hardware.',
            ),
          ),
        );
      return;
    }

    if (!robot.isPresetWithinLimits(preset)) {
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(
          const SnackBar(
            content: Text(
              'Preset angles exceed calibrated joint limits and cannot be sent.',
            ),
          ),
        );
      return;
    }

    if (robot.emergencyStopped) return;

    final result = await esp32.sendCommand({
      'type': 'preset',
      'id': preset.id,
      'name': preset.name,
      'angles': preset.angles,
    });

    if (result.success) {
      robot.applyPreset(preset);
    }

    if (context.mounted) {
      showCommandFeedback(context, result);
    }
  }

  @override
  Widget build(BuildContext context) {
    final robot = context.watch<RobotProvider>();
    final esp32 = context.watch<Esp32Service>();
    final canUsePresets = robot.canUsePresets;

    final String bannerText;
    final IconData bannerIcon;
    final Color bannerColor;

    if (robot.emergencyStopped) {
      bannerText =
          'Emergency Stop Active · Applying presets is locked until controls are resumed.';
      bannerIcon = Icons.emergency;
      bannerColor = Colors.redAccent;
    } else if (robot.isManualMode) {
      bannerText =
          'Manual Mode · Preset controls are disabled. Switch to Preset or Demo Mode in Settings.';
      bannerIcon = Icons.lock_outline;
      bannerColor = Colors.orange;
    } else if (robot.isDemoMode) {
      bannerText =
          'DEMO MODE · Preset selection updates simulated angles only. No physical hardware is moving.';
      bannerIcon = Icons.play_circle_outline;
      bannerColor = presetBlue;
    } else {
      bannerText =
          'Preset Mode · Select a built-in or custom position to apply.';
      bannerIcon = Icons.bookmark_outline;
      bannerColor = presetBlue;
    }

    return SafeArea(
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(20),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text(
              'Preset Positions',
              style: TextStyle(fontSize: 26, fontWeight: FontWeight.bold),
            ),
            const SizedBox(height: 6),
            const Text(
              'Choose a saved robotic arm position',
              style: TextStyle(color: Colors.white54),
            ),
            const SizedBox(height: 20),
            Container(
              padding: const EdgeInsets.all(15),
              decoration: BoxDecoration(
                color: presetPanel,
                borderRadius: BorderRadius.circular(15),
              ),
              child: Row(
                children: [
                  Icon(bannerIcon, color: bannerColor),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      bannerText,
                      style: const TextStyle(fontSize: 12),
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 25),
            const Text(
              'BUILT-IN PRESETS',
              style: TextStyle(
                color: presetBlue,
                fontWeight: FontWeight.bold,
                letterSpacing: 1.5,
              ),
            ),
            const SizedBox(height: 12),
            ...robot.builtInPresets.map(
              (preset) => _PresetCard(
                preset: preset,
                onApply: canUsePresets && !esp32.sendingCommand
                    ? () => _applyPreset(context, robot, esp32, preset)
                    : null,
                onDisabledTap: () => _showUnavailableMessage(context, robot),
              ),
            ),
            const SizedBox(height: 25),
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                const Text(
                  'MY CUSTOM POSITIONS',
                  style: TextStyle(
                    color: presetBlue,
                    fontWeight: FontWeight.bold,
                    letterSpacing: 1.2,
                  ),
                ),
                Text(
                  '${robot.customPresets.length} saved',
                  style: const TextStyle(color: Colors.white54),
                ),
              ],
            ),
            const SizedBox(height: 12),
            GestureDetector(
              onTap: canUsePresets
                  ? null
                  : () => _showUnavailableMessage(context, robot),
              child: SizedBox(
                width: double.infinity,
                height: 52,
                child: ElevatedButton.icon(
                  onPressed: canUsePresets
                      ? () => _showSaveDialog(context)
                      : null,
                  icon: const Icon(Icons.add),
                  label: const Text('Save Current Position'),
                ),
              ),
            ),
            const SizedBox(height: 14),
            if (robot.customPresets.isEmpty)
              Container(
                width: double.infinity,
                padding: const EdgeInsets.all(25),
                decoration: BoxDecoration(
                  color: presetPanel,
                  borderRadius: BorderRadius.circular(16),
                ),
                child: const Column(
                  children: [
                    Icon(
                      Icons.bookmark_add_outlined,
                      size: 38,
                      color: Colors.white38,
                    ),
                    SizedBox(height: 10),
                    Text(
                      'No custom positions yet',
                      style: TextStyle(color: Colors.white70),
                    ),
                    SizedBox(height: 5),
                    Text(
                      'Adjust your servo angles and save them here.',
                      textAlign: TextAlign.center,
                      style: TextStyle(color: Colors.white38, fontSize: 12),
                    ),
                  ],
                ),
              )
            else
              ...robot.customPresets.map(
                (preset) => _PresetCard(
                  preset: preset,
                  onApply: canUsePresets && !esp32.sendingCommand
                      ? () => _applyPreset(context, robot, esp32, preset)
                      : null,
                  onDelete: canUsePresets
                      ? () => _confirmDelete(context, preset)
                      : null,
                  onDisabledTap: () => _showUnavailableMessage(context, robot),
                ),
              ),
            const SizedBox(height: 20),
          ],
        ),
      ),
    );
  }
}

class _PresetCard extends StatelessWidget {
  final RobotPreset preset;
  final VoidCallback? onApply;
  final VoidCallback? onDelete;
  final VoidCallback? onDisabledTap;

  const _PresetCard({
    required this.preset,
    required this.onApply,
    this.onDelete,
    this.onDisabledTap,
  });

  @override
  Widget build(BuildContext context) {
    final icons = {
      'home': Icons.home_outlined,
      'standby': Icons.pause_circle_outline,
      'pick': Icons.back_hand_outlined,
      'reach': Icons.open_with,
    };

    return Container(
      margin: const EdgeInsets.only(bottom: 12),
      padding: const EdgeInsets.all(15),
      decoration: BoxDecoration(
        color: presetPanel,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: Colors.white10),
      ),
      child: Column(
        children: [
          Row(
            children: [
              Container(
                padding: const EdgeInsets.all(11),
                decoration: BoxDecoration(
                  color: presetBlue.withValues(alpha: 0.12),
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Icon(
                  icons[preset.id] ?? Icons.bookmark_outline,
                  color: presetBlue,
                ),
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
                        fontSize: 15,
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      '${preset.isCustom ? 'Custom position' : 'Built-in position'} · ${preset.isCalibrated ? 'Calibrated' : 'Uncalibrated demo angles'}',
                      style: const TextStyle(
                        color: Colors.white54,
                        fontSize: 11,
                      ),
                    ),
                  ],
                ),
              ),
              if (onDelete != null)
                IconButton(
                  onPressed: onDelete,
                  icon: const Icon(
                    Icons.delete_outline,
                    color: Colors.redAccent,
                  ),
                ),
            ],
          ),
          const SizedBox(height: 12),
          Wrap(
            spacing: 7,
            runSpacing: 7,
            children: preset.angles.entries.map((entry) {
              return Chip(
                label: Text('${entry.key}: ${entry.value.round()}°'),
                backgroundColor: const Color(0xFF233249),
                side: BorderSide.none,
                labelStyle: const TextStyle(fontSize: 10),
                visualDensity: VisualDensity.compact,
              );
            }).toList(),
          ),
          const SizedBox(height: 10),
          GestureDetector(
            onTap: onApply == null ? onDisabledTap : null,
            child: SizedBox(
              width: double.infinity,
              child: OutlinedButton.icon(
                onPressed: onApply,
                icon: const Icon(Icons.play_arrow),
                label: const Text('Apply Position'),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
