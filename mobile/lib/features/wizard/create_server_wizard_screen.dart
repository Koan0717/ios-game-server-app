import 'dart:math' as math;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/models/minecraft_presets.dart';
import '../../core/models/models.dart';
import '../../core/providers/app_providers.dart';
import '../../core/services/game_server_repository.dart';
import '../../core/theme/app_theme.dart';
import '../dashboard/widgets/game_ui_helpers.dart';
import '../server_detail/server_detail_screen.dart';
import 'package:gameforge_app/core/utils/ascii_input.dart';

class _EnvRow {
  _EnvRow({String key = '', String value = ''})
    : keyController = TextEditingController(text: key),
      valueController = TextEditingController(text: value);

  final TextEditingController keyController;
  final TextEditingController valueController;

  void dispose() {
    keyController.dispose();
    valueController.dispose();
  }
}

class _VolumeRow {
  _VolumeRow({String path = ''}) : controller = TextEditingController(text: path);

  final TextEditingController controller;

  void dispose() {
    controller.dispose();
  }
}

/// 3-step server creation wizard supporting all 8 templates, Java/MOD loaders, custom Docker, and Auto-Sleep.
class CreateServerWizardScreen extends ConsumerStatefulWidget {
  const CreateServerWizardScreen({super.key});

  @override
  ConsumerState<CreateServerWizardScreen> createState() =>
      _CreateServerWizardScreenState();
}

class _CreateServerWizardScreenState
    extends ConsumerState<CreateServerWizardScreen> {
  static const List<double> _cpuOptions = [0.5, 1.0, 2.0, 4.0, 8.0];
  static const List<String> _categoryFilters = [
    'all',
    'sandbox',
    'survival',
    'factory',
    'custom',
    'lan',
  ];

  int _step = 0;
  bool _submitting = false;
  bool _initializedDefaults = false;

  // Step 1: template selection
  String _searchQuery = '';
  String _selectedCategory = 'all';
  GameTemplate? _selectedTemplate;

  // Step 2: resources, Java/MOD & custom docker
  final _step2FormKey = GlobalKey<FormState>();
  final _nameController = TextEditingController();
  final _portController = TextEditingController();
  final _dockerImageController = TextEditingController();
  final _dockerTagController = TextEditingController();
  final _startupCommandController = TextEditingController();
  final _mcLoaderVersionController = TextEditingController();
  final _mcModrinthController = TextEditingController();
  final _customMcVersionController = TextEditingController(text: '1.21.4');
  final List<_EnvRow> _envRows = [];
  final List<_VolumeRow> _volumeRows = [];

  String? _selectedHostId;
  int _maxPlayers = 16;
  int _memoryLimitMb = 2048;
  int _memoryMinMb = 1024;
  double _cpuLimitCores = 2.0;

  // Minecraft Java & MOD loader presets
  MinecraftModLoader _mcLoader = MinecraftModLoader.paper;
  JavaRuntimeVersion _mcJavaVersion = JavaRuntimeVersion.java21;
  String _mcVersion = '1.21.4';
  String _mcVersionGroup = 'popular';
  bool _useAikarFlags = true;

  // Step 3: dynamic config, whitelist & auto-sleep
  final Map<String, String> _configValues = {};
  final Map<String, TextEditingController> _fieldControllers = {};
  final _whitelistController = TextEditingController();
  bool _whitelistEnabled = false;
  AutoSleepConfig _autoSleep = const AutoSleepConfig();

  @override
  void initState() {
    super.initState();
    _autoSleep = ref.read(defaultAutoSleepProvider);
  }

  @override
  void dispose() {
    _nameController.dispose();
    _portController.dispose();
    _dockerImageController.dispose();
    _dockerTagController.dispose();
    _startupCommandController.dispose();
    _mcLoaderVersionController.dispose();
    _mcModrinthController.dispose();
    _customMcVersionController.dispose();
    _whitelistController.dispose();
    _disposeEnvAndVolumes();
    _disposeFieldControllers();
    super.dispose();
  }

  void _disposeEnvAndVolumes() {
    for (final row in _envRows) {
      row.dispose();
    }
    _envRows.clear();
    for (final row in _volumeRows) {
      row.dispose();
    }
    _volumeRows.clear();
  }

  void _disposeFieldControllers() {
    for (final c in _fieldControllers.values) {
      c.dispose();
    }
    _fieldControllers.clear();
  }

  void _selectTemplate(GameTemplate template) {
    final isSame = _selectedTemplate?.id == template.id;
    setState(() {
      _selectedTemplate = template;
      if (!isSame) {
        _nameController.text = '${template.name} サーバー';
        _portController.text = template.defaultPort.toString();
        _maxPlayers = template.defaultMaxPlayers.clamp(1, 64);
        _memoryLimitMb = math.max(
          template.minMemoryMb,
          template.recommendedMemoryMb,
        );
        _memoryMinMb = math.min(
          _memoryLimitMb,
          template.id == 'minecraft-java' ? 2048 : template.minMemoryMb,
        );
        _mcLoader = MinecraftModLoader.fromEnv(template.defaultEnv['TYPE']);
        _mcVersion = template.defaultEnv['VERSION'] ?? '1.21.4';
        _mcVersionGroup = 'popular';
        _customMcVersionController.text = _mcVersion;
        _mcJavaVersion = JavaRuntimeVersion.fromMajor(
          template.defaultEnv['JAVA_VERSION'] ??
              recommendedJavaForMcVersion(_mcVersion).majorVersion,
        );
        _useAikarFlags = true;
        _mcLoaderVersionController.clear();
        _mcModrinthController.clear();
        _cpuLimitCores = template.isLanRoom
            ? 1.0
            : (template.recommendedMemoryMb >= 8192 ? 4.0 : 2.0);
        _dockerImageController.text = template.dockerImage;
        _dockerTagController.text = template.defaultTag;
        _startupCommandController.text = '';
        _whitelistEnabled = false;
        _whitelistController.clear();

        _disposeEnvAndVolumes();
        if (template.isCustomDocker) {
          _envRows.add(_EnvRow(key: 'TZ', value: 'Asia/Tokyo'));
          _volumeRows.add(_VolumeRow(path: '/data/custom:/data'));
        }

        _disposeFieldControllers();
        _configValues.clear();
        for (final field in template.configFields) {
          final initial =
              template.defaultEnv[field.key] ??
              template.defaultProperties[field.key] ??
              field.defaultValue;
          _configValues[field.key] = initial;
          if (field.type == 'string' || field.type == 'int') {
            _fieldControllers[field.key] = TextEditingController(text: initial);
          }
        }
      }
    });
  }

  void _ensureInitialDefaults(List<GameTemplate> templates) {
    if (_initializedDefaults) return;
    _initializedDefaults = true;
    final activeHost = ref.read(activeHostProvider);
    _selectedHostId ??= activeHost?.id;
    if (_selectedTemplate == null && templates.isNotEmpty) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && _selectedTemplate == null) {
          _selectTemplate(templates.first);
        }
      });
    }
  }

  void _goNext() {
    if (_step == 0) {
      if (_selectedTemplate == null) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('テンプレートを選択してください')),
        );
        return;
      }
      setState(() {
        _step = 1;
      });
      return;
    }

    if (_step == 1) {
      final form = _step2FormKey.currentState;
      if (form != null && !form.validate()) return;
      setState(() {
        _step = 2;
      });
    }
  }

  void _goBack() {
    if (_step > 0) {
      setState(() {
        _step -= 1;
      });
    }
  }

  int _memoryMaxForTemplate(GameTemplate template) {
    if (template.isLanRoom) return 2048;
    return math.max(template.recommendedMemoryMb * 2, 16384);
  }

  int _memoryStepForTemplate(GameTemplate template) {
    if (template.isLanRoom) return 64;
    if (template.minMemoryMb >= 1024) return 512;
    return 256;
  }

  Future<void> _submit({required bool autoStart}) async {
    final template = _selectedTemplate;
    if (template == null || _submitting) return;

    setState(() {
      _submitting = true;
    });

    try {
      final envVars = <String, String>{...template.defaultEnv};
      final properties = <String, String>{...template.defaultProperties};

      for (final field in template.configFields) {
        if (template.isCustomDocker &&
            (field.key == 'dockerImage' || field.key == 'startupCommand')) {
          continue;
        }
        final value = _fieldControllers.containsKey(field.key)
            ? _fieldControllers[field.key]!.text.trim()
            : (_configValues[field.key] ?? field.defaultValue);

        final isEnv =
            template.defaultEnv.containsKey(field.key) ||
            (!template.defaultProperties.containsKey(field.key) &&
                field.key == field.key.toUpperCase());
        if (isEnv) {
          envVars[field.key] = value;
        } else {
          properties[field.key] = value;
        }
      }

      List<String>? volumeMounts;
      String? startupCommand;
      String? dockerImage;
      String? dockerTag;

      if (template.id == 'minecraft-java') {
        final safeMin = _memoryMinMb.clamp(512, _memoryLimitMb);
        dockerTag = _mcJavaVersion.dockerTag;
        envVars['TYPE'] = _mcLoader.envValue;
        envVars['VERSION'] = _mcVersion;
        envVars['JAVA_VERSION'] = _mcJavaVersion.majorVersion;
        envVars['MEMORY'] = '${_memoryLimitMb}M';
        envVars['MEMORY_MIN_MB'] = '$safeMin';
        envVars['INIT_MEMORY'] = '${safeMin}M';
        envVars['USE_AIKAR_FLAGS'] = '$_useAikarFlags';
        final loaderVer = _mcLoaderVersionController.text.trim();
        if (loaderVer.isNotEmpty) {
          envVars['MOD_LOADER_VERSION'] = loaderVer;
        }
        final modrinth = _mcModrinthController.text.trim();
        if (modrinth.isNotEmpty) {
          envVars['MODRINTH_PROJECTS'] = modrinth;
        }
      }

      if (template.isCustomDocker) {
        dockerImage = _dockerImageController.text.trim();
        dockerTag = _dockerTagController.text.trim().isEmpty
            ? 'latest'
            : _dockerTagController.text.trim();
        startupCommand = _startupCommandController.text.trim();

        envVars.clear();
        for (final row in _envRows) {
          final k = row.keyController.text.trim();
          final v = row.valueController.text.trim();
          if (k.isNotEmpty) {
            envVars[k] = v;
          }
        }
        volumeMounts = _volumeRows
            .map((r) => r.controller.text.trim())
            .where((s) => s.isNotEmpty)
            .toList();
      }

      final port = int.tryParse(_portController.text.trim()) ?? template.defaultPort;
      final request = CreateServerRequest(
        name: _nameController.text.trim(),
        templateId: template.id,
        hostId: _selectedHostId,
        port: port,
        maxPlayers: _maxPlayers,
        memoryLimitMb: _memoryLimitMb,
        cpuLimitCores: _cpuLimitCores,
        dockerImage: dockerImage,
        dockerTag: dockerTag,
        envVars: envVars,
        properties: properties,
        volumeMounts: volumeMounts,
        startupCommand: startupCommand,
        autoSleep: _autoSleep,
      );

      final created = await ref
          .read(serversProvider.notifier)
          .createServer(request);

      final whitelistNames = _whitelistController.text
          .split(',')
          .map((e) => e.trim())
          .where((e) => e.isNotEmpty)
          .toList();
      if (_whitelistEnabled || whitelistNames.isNotEmpty) {
        final nextConfig = created.config.copyWith(
          whitelistEnabled: _whitelistEnabled,
          whitelist: whitelistNames,
        );
        final updatedResult = await ref
            .read(repositoryProvider)
            .updateConfig(created.id, nextConfig);
        ref
            .read(serversProvider.notifier)
            .applyUpdatedServer(updatedResult.server);
      }

      if (autoStart) {
        try {
          await ref.read(serversProvider.notifier).startServer(created.id);
        } catch (startErr) {
          if (mounted) {
            ScaffoldMessenger.of(context).showSnackBar(
              SnackBar(
                content: Text('サーバーは作成されましたが起動に失敗しました: $startErr'),
              ),
            );
          }
        }
      }

      if (!mounted) return;
      Navigator.of(context).pushReplacement(
        MaterialPageRoute<void>(
          builder: (_) => ServerDetailScreen(serverId: created.id),
        ),
      );
    } catch (e) {
      if (!mounted) return;
      final msg = e is ApiException ? e.message : e.toString();
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          backgroundColor: AppColors.error.withValues(alpha: 0.92),
          content: Text('サーバーの作成に失敗しました: $msg'),
        ),
      );
    } finally {
      if (mounted) {
        setState(() {
          _submitting = false;
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final templatesAsync = ref.watch(templatesProvider);
    final hosts = ref.watch(hostsProvider).value ?? const <HostNode>[];

    return Scaffold(
      appBar: AppBar(title: const Text('サーバー作成ウィザード')),
      body: templatesAsync.when(
        loading: () => const Center(child: CircularProgressIndicator()),
        error: (error, _) => Center(
          child: Padding(
            padding: const EdgeInsets.all(24),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                const Icon(
                  Icons.error_outline_rounded,
                  size: 40,
                  color: AppColors.error,
                ),
                const SizedBox(height: 12),
                Text('テンプレートの取得に失敗しました: $error'),
                const SizedBox(height: 16),
                FilledButton(
                  onPressed: () => ref.invalidate(templatesProvider),
                  child: const Text('再試行'),
                ),
              ],
            ),
          ),
        ),
        data: (templates) {
          _ensureInitialDefaults(templates);
          return Column(
            children: [
              _WizardStepIndicator(currentStep: _step),
              const Divider(),
              Expanded(
                child: SingleChildScrollView(
                  padding: const EdgeInsets.fromLTRB(16, 16, 16, 24),
                  child: switch (_step) {
                    0 => _buildStep1Templates(templates),
                    1 => _buildStep2Resources(hosts),
                    _ => _buildStep3Config(hosts),
                  },
                ),
              ),
              _buildBottomBar(),
            ],
          );
        },
      ),
    );
  }

  Widget _buildStep1Templates(List<GameTemplate> templates) {
    final query = _searchQuery.trim().toLowerCase();
    final filtered = templates.where((t) {
      final matchesCategory =
          _selectedCategory == 'all' || t.category == _selectedCategory;
      final matchesQuery =
          query.isEmpty ||
          t.name.toLowerCase().contains(query) ||
          t.description.toLowerCase().contains(query) ||
          t.id.toLowerCase().contains(query);
      return matchesCategory && matchesQuery;
    }).toList();

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        TextField(
          decoration: const InputDecoration(
            hintText: 'ゲーム・テンプレートを検索…',
            prefixIcon: Icon(Icons.search_rounded),
          ),
          onChanged: (value) {
            setState(() {
              _searchQuery = value;
            });
          },
        ),
        const SizedBox(height: 12),
        SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: Row(
            children: _categoryFilters.map((cat) {
              final label = cat == 'all' ? 'すべて' : categoryLabel(cat);
              return Padding(
                padding: const EdgeInsets.only(right: 8),
                child: FilterChip(
                  label: Text(label),
                  selected: _selectedCategory == cat,
                  onSelected: (_) {
                    setState(() {
                      _selectedCategory = cat;
                    });
                  },
                ),
              );
            }).toList(),
          ),
        ),
        const SizedBox(height: 14),
        if (filtered.isEmpty)
          const Card(
            child: Padding(
              padding: EdgeInsets.all(24),
              child: Text(
                '一致するテンプレートが見つかりません。',
                textAlign: TextAlign.center,
                style: TextStyle(color: AppColors.textSecondary),
              ),
            ),
          )
        else
          LayoutBuilder(
            builder: (context, constraints) {
              final useTwoCols = constraints.maxWidth >= 560;
              if (!useTwoCols) {
                return Column(
                  children: filtered.map((t) {
                    return Padding(
                      padding: const EdgeInsets.only(bottom: 10),
                      child: _TemplateCard(
                        template: t,
                        selected: _selectedTemplate?.id == t.id,
                        onTap: () => _selectTemplate(t),
                      ),
                    );
                  }).toList(),
                );
              }
              return Wrap(
                spacing: 12,
                runSpacing: 12,
                children: filtered.map((t) {
                  final width = (constraints.maxWidth - 12) / 2;
                  return SizedBox(
                    width: width,
                    child: _TemplateCard(
                      template: t,
                      selected: _selectedTemplate?.id == t.id,
                      onTap: () => _selectTemplate(t),
                    ),
                  );
                }).toList(),
              );
            },
          ),
      ],
    );
  }

  Widget _buildStep2Resources(List<HostNode> hosts) {
    final template = _selectedTemplate;
    if (template == null) return const SizedBox.shrink();

    final minMem = template.minMemoryMb;
    final maxMem = math.max(_memoryMaxForTemplate(template), minMem + 256);
    final stepMem = _memoryStepForTemplate(template);
    final divisions = math.max(1, ((maxMem - minMem) / stepMem).round());
    final clampedMem = _memoryLimitMb.clamp(minMem, maxMem);
    final hostIdValue = hosts.any((h) => h.id == _selectedHostId)
        ? _selectedHostId
        : (hosts.isNotEmpty ? hosts.first.id : null);

    return Form(
      key: _step2FormKey,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Card(
            child: Padding(
              padding: const EdgeInsets.all(14),
              child: Row(
                children: [
                  GameIconBadge(
                    iconKey: template.id,
                    category: template.category,
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          template.name,
                          style: const TextStyle(
                            fontSize: 15,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                        Text(
                          '${categoryLabel(template.category)} • ${template.protocol.toUpperCase()} :${template.defaultPort}',
                          style: const TextStyle(
                            fontSize: 12,
                            color: AppColors.textSecondary,
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 14),
          Card(
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  TextFormField(
                    controller: _nameController,
                    decoration: const InputDecoration(
                      labelText: 'サーバー名',
                      hintText: '例: フレンド用サバイバル鯖',
                      prefixIcon: Icon(Icons.edit_outlined),
                    ),
                    validator: (value) {
                      if ((value ?? '').trim().isEmpty) {
                        return 'サーバー名を入力してください';
                      }
                      return null;
                    },
                  ),
                  const SizedBox(height: 12),
                  if (hosts.isNotEmpty) ...[
                    InputDecorator(
                      decoration: const InputDecoration(
                        labelText: '配置ホスト',
                        prefixIcon: Icon(Icons.hub_outlined),
                        contentPadding: EdgeInsets.symmetric(
                          horizontal: 12,
                          vertical: 6,
                        ),
                      ),
                      child: DropdownButtonHideUnderline(
                        child: DropdownButton<String>(
                          value: hostIdValue,
                          isExpanded: true,
                          isDense: true,
                          dropdownColor: AppColors.surfaceHigh,
                          items: hosts.map((h) {
                            return DropdownMenuItem<String>(
                              value: h.id,
                              child: Text(
                                h.name,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                              ),
                            );
                          }).toList(),
                          onChanged: (next) {
                            setState(() {
                              _selectedHostId = next;
                            });
                          },
                        ),
                      ),
                    ),
                    const SizedBox(height: 12),
                  ],
                  TextFormField(
                    controller: _portController,
                    keyboardType: TextInputType.number,
                    inputFormatters: AsciiInput.digits,
                    decoration: InputDecoration(
                      labelText: 'ポート番号 (${template.protocol.toUpperCase()})',
                      hintText: template.defaultPort.toString(),
                      prefixIcon: const Icon(Icons.settings_ethernet_rounded),
                    ),
                    validator: (value) {
                      final parsed = int.tryParse((value ?? '').trim());
                      if (parsed == null || parsed < 1 || parsed > 65535) {
                        return '1〜65535の有効なポート番号を入力してください';
                      }
                      return null;
                    },
                  ),
                  const SizedBox(height: 16),
                  Row(
                    children: [
                      const Text('最大プレイヤー数'),
                      const Spacer(),
                      Text(
                        '$_maxPlayers 人',
                        style: const TextStyle(
                          fontWeight: FontWeight.w700,
                          color: AppColors.primary,
                        ),
                      ),
                    ],
                  ),
                  Slider(
                    value: _maxPlayers.clamp(1, 64).toDouble(),
                    min: 1,
                    max: 64,
                    divisions: 63,
                    label: '$_maxPlayers人',
                    onChanged: (val) {
                      setState(() {
                        _maxPlayers = val.round();
                      });
                    },
                  ),
                  const SizedBox(height: 8),
                  Row(
                    children: [
                      const Text('割り当てメモリ (RAM)'),
                      const Spacer(),
                      Text(
                        formatMemoryMb(clampedMem),
                        style: const TextStyle(
                          fontWeight: FontWeight.w700,
                          color: AppColors.accent,
                        ),
                      ),
                    ],
                  ),
                  Slider(
                    value: clampedMem.toDouble(),
                    min: minMem.toDouble(),
                    max: maxMem.toDouble(),
                    divisions: divisions,
                    label: formatMemoryMb(clampedMem),
                    onChanged: (val) {
                      setState(() {
                        _memoryLimitMb = val.round();
                      });
                    },
                  ),
                  Text(
                    '最小: ${formatMemoryMb(template.minMemoryMb)} / 推奨: ${formatMemoryMb(template.recommendedMemoryMb)}',
                    style: const TextStyle(
                      fontSize: 11.5,
                      color: AppColors.textMuted,
                    ),
                  ),
                  const SizedBox(height: 14),
                  const Text(
                    'CPUコア数',
                    style: TextStyle(
                      fontSize: 13,
                      color: AppColors.textSecondary,
                    ),
                  ),
                  const SizedBox(height: 8),
                  Wrap(
                    spacing: 8,
                    runSpacing: 6,
                    children: _cpuOptions.map((cores) {
                      return ChoiceChip(
                        label: Text(formatCpuCores(cores)),
                        selected: (_cpuLimitCores - cores).abs() < 0.01,
                        onSelected: (_) {
                          setState(() {
                            _cpuLimitCores = cores;
                          });
                        },
                      );
                    }).toList(),
                  ),
                ],
              ),
            ),
          ),
          if (template.id == 'minecraft-java') ...[
            const SizedBox(height: 14),
            _buildJavaModSection(minMem: minMem, maxMem: maxMem),
          ],
          if (template.isCustomDocker) ...[
            const SizedBox(height: 14),
            _buildCustomDockerSection(),
          ],
        ],
      ),
    );
  }

  Widget _buildJavaModSection({required int minMem, required int maxMem}) {
    final recommendedJava = recommendedJavaForMcVersion(_mcVersion);
    final safeMin = _memoryMinMb.clamp(512, _memoryLimitMb.clamp(512, maxMem));
    final safeMax = _memoryLimitMb.clamp(minMem, maxMem);

    return Card(
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(AppTheme.cardRadius),
        side: BorderSide(color: AppColors.primary.withValues(alpha: 0.45)),
      ),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const Row(
              children: [
                Icon(Icons.extension_rounded, color: AppColors.primary, size: 19),
                SizedBox(width: 8),
                Expanded(
                  child: Text(
                    'Java バージョン & MOD サーバー設定',
                    style: TextStyle(fontSize: 14.5, fontWeight: FontWeight.w700),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 6),
            Text(
              'Docker イメージ: itzg/minecraft-server:${_mcJavaVersion.dockerTag}  •  推奨: ${recommendedJava.label}',
              style: const TextStyle(fontSize: 11.5, color: AppColors.textSecondary),
            ),
            const SizedBox(height: 12),
            const Text(
              'MOD ローダー / サーバー種別',
              style: TextStyle(fontSize: 12.5, color: AppColors.textSecondary),
            ),
            const SizedBox(height: 6),
            Wrap(
              spacing: 6,
              runSpacing: 6,
              children: MinecraftModLoader.values.map((loader) {
                return ChoiceChip(
                  label: Text(loader.displayName),
                  selected: _mcLoader == loader,
                  onSelected: (_) => setState(() => _mcLoader = loader),
                  visualDensity: VisualDensity.compact,
                );
              }).toList(),
            ),
            const SizedBox(height: 4),
            Text(
              _mcLoader.description,
              style: const TextStyle(fontSize: 11.5, color: AppColors.textMuted),
            ),
            const SizedBox(height: 12),
            const Text(
              'Minecraft バージョン（Java 自動連動）',
              style: TextStyle(fontSize: 12.5, color: AppColors.textSecondary),
            ),
            const SizedBox(height: 6),
            SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: Row(
                children: kMinecraftVersionGroups.map((g) {
                  return Padding(
                    padding: const EdgeInsets.only(right: 6),
                    child: ChoiceChip(
                      label: Text(g.label, style: const TextStyle(fontSize: 11.5)),
                      selected: _mcVersionGroup == g.id,
                      onSelected: (_) => setState(() => _mcVersionGroup = g.id),
                      visualDensity: VisualDensity.compact,
                    ),
                  );
                }).toList(),
              ),
            ),
            const SizedBox(height: 6),
            Builder(
              builder: (_) {
                final activeGroup = kMinecraftVersionGroups.firstWhere(
                  (g) => g.id == _mcVersionGroup,
                  orElse: () => kMinecraftVersionGroups.first,
                );
                final versions =
                    activeGroup.versions.contains(_mcVersion) ||
                        _mcVersion.trim().isEmpty
                    ? activeGroup.versions
                    : [_mcVersion, ...activeGroup.versions];
                return Wrap(
                  spacing: 6,
                  runSpacing: 6,
                  children: versions.map((v) {
                    final tag = minecraftVersionTag(v);
                    return ChoiceChip(
                      label: Text(tag == null ? v : '$v ($tag)'),
                      selected: _mcVersion == v,
                      onSelected: (_) {
                        setState(() {
                          _mcVersion = v;
                          _customMcVersionController.text = v;
                          _mcJavaVersion = recommendedJavaForMcVersion(v);
                        });
                      },
                      visualDensity: VisualDensity.compact,
                    );
                  }).toList(),
                );
              },
            ),
            const SizedBox(height: 8),
            TextFormField(
              controller: _customMcVersionController,
              decoration: const InputDecoration(
                labelText: 'カスタム MC バージョン入力 (任意)',
                hintText: '例: 1.21.5, 1.8.9, 1.7.10, LATEST',
                isDense: true,
              ),
              onChanged: (value) {
                final trimmed = value.trim();
                if (trimmed.isEmpty) return;
                setState(() {
                  _mcVersion = trimmed;
                  _mcJavaVersion = recommendedJavaForMcVersion(trimmed);
                });
              },
            ),
            const SizedBox(height: 12),
            const Text(
              'Java バージョン',
              style: TextStyle(fontSize: 12.5, color: AppColors.textSecondary),
            ),
            const SizedBox(height: 6),
            Wrap(
              spacing: 6,
              runSpacing: 6,
              children: JavaRuntimeVersion.values.map((jv) {
                final isRec = jv == recommendedJava;
                return ChoiceChip(
                  label: Text(isRec ? '${jv.label} (推奨)' : jv.label),
                  selected: _mcJavaVersion == jv,
                  onSelected: (_) => setState(() => _mcJavaVersion = jv),
                  visualDensity: VisualDensity.compact,
                );
              }).toList(),
            ),
            const SizedBox(height: 12),
            SizedBox(
              width: double.infinity,
              child: Wrap(
                alignment: WrapAlignment.spaceBetween,
                crossAxisAlignment: WrapCrossAlignment.center,
                spacing: 8,
                runSpacing: 2,
                children: [
                  const Text('最小 RAM (-Xms)', style: TextStyle(fontSize: 13)),
                  Text(
                    '${formatMemoryMb(safeMin)} / 最大 ${formatMemoryMb(safeMax)}',
                    style: const TextStyle(
                      fontSize: 12.5,
                      fontWeight: FontWeight.w700,
                      color: AppColors.primary,
                    ),
                  ),
                ],
              ),
            ),
            Slider(
              value: safeMin.toDouble(),
              min: 512,
              max: math.max(512, safeMax).toDouble(),
              divisions: math.max(1, ((math.max(512, safeMax) - 512) / 512).round()),
              label: formatMemoryMb(safeMin),
              onChanged: (v) => setState(() => _memoryMinMb = v.round()),
            ),
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text(
                'Aikar\'s G1GC 最適化フラグ',
                style: TextStyle(fontSize: 13),
              ),
              subtitle: const Text(
                'MOD サーバーや大人数プレイ時のラグ（GC停止）を軽減',
                style: TextStyle(fontSize: 11.5),
              ),
              value: _useAikarFlags,
              onChanged: (v) => setState(() => _useAikarFlags = v),
            ),
            if (_mcLoader.supportsMods) ...[
              const SizedBox(height: 8),
              TextFormField(
                controller: _mcLoaderVersionController,
                decoration: InputDecoration(
                  labelText: '${_mcLoader.displayName} バージョン (任意)',
                  hintText: '空欄で推奨最新版を自動取得',
                  isDense: true,
                ),
              ),
              const SizedBox(height: 10),
              TextFormField(
                controller: _mcModrinthController,
                decoration: const InputDecoration(
                  labelText: 'Modrinth MOD スラッグ (カンマ区切り・任意)',
                  hintText: '例: lithium, ferrite-core, jei',
                  isDense: true,
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }

  Widget _buildCustomDockerSection() {
    return Card(
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(AppTheme.cardRadius),
        side: BorderSide(color: AppColors.accent.withValues(alpha: 0.45)),
      ),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                const Icon(Icons.widgets_rounded, color: AppColors.accent),
                const SizedBox(width: 8),
                Text(
                  'Custom Docker 設定',
                  style: Theme.of(context).textTheme.titleMedium,
                ),
              ],
            ),
            const SizedBox(height: 12),
            TextFormField(
              controller: _dockerImageController,
              autocorrect: false,
              decoration: const InputDecoration(
                labelText: 'Docker イメージ',
                hintText: '例: cm2network/cs2',
                prefixIcon: Icon(Icons.layers_rounded),
              ),
              validator: (value) {
                if ((value ?? '').trim().isEmpty) {
                  return 'Dockerイメージ名を入力してください';
                }
                return null;
              },
            ),
            const SizedBox(height: 12),
            TextFormField(
              controller: _dockerTagController,
              autocorrect: false,
              decoration: const InputDecoration(
                labelText: 'イメージタグ',
                hintText: 'latest',
                prefixIcon: Icon(Icons.sell_outlined),
              ),
            ),
            const SizedBox(height: 12),
            TextFormField(
              controller: _startupCommandController,
              autocorrect: false,
              decoration: const InputDecoration(
                labelText: '起動コマンド（任意）',
                hintText: '例: ./start.sh --port 8000',
                prefixIcon: Icon(Icons.terminal_rounded),
              ),
            ),
            const SizedBox(height: 16),
            Row(
              children: [
                const Text(
                  '環境変数 (ENV)',
                  style: TextStyle(fontWeight: FontWeight.w600),
                ),
                const Spacer(),
                TextButton.icon(
                  onPressed: () {
                    setState(() {
                      _envRows.add(_EnvRow());
                    });
                  },
                  icon: const Icon(Icons.add_rounded, size: 18),
                  label: const Text('環境変数を追加'),
                ),
              ],
            ),
            if (_envRows.isEmpty)
              const Text(
                '追加された環境変数はありません',
                style: TextStyle(fontSize: 12, color: AppColors.textMuted),
              ),
            for (var i = 0; i < _envRows.length; i++) ...[
              const SizedBox(height: 8),
              Row(
                children: [
                  Expanded(
                    flex: 2,
                    child: TextField(
                      controller: _envRows[i].keyController,
                      autocorrect: false,
                      decoration: const InputDecoration(
                        labelText: 'KEY',
                        isDense: true,
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    flex: 3,
                    child: TextField(
                      controller: _envRows[i].valueController,
                      autocorrect: false,
                      decoration: const InputDecoration(
                        labelText: 'VALUE',
                        isDense: true,
                      ),
                    ),
                  ),
                  IconButton(
                    tooltip: '削除',
                    visualDensity: VisualDensity.compact,
                    onPressed: () {
                      setState(() {
                        final removed = _envRows.removeAt(i);
                        removed.dispose();
                      });
                    },
                    icon: const Icon(
                      Icons.delete_outline_rounded,
                      color: AppColors.error,
                    ),
                  ),
                ],
              ),
            ],
            const SizedBox(height: 16),
            Row(
              children: [
                const Text(
                  'ボリュームマウント',
                  style: TextStyle(fontWeight: FontWeight.w600),
                ),
                const Spacer(),
                TextButton.icon(
                  onPressed: () {
                    setState(() {
                      _volumeRows.add(_VolumeRow());
                    });
                  },
                  icon: const Icon(Icons.add_rounded, size: 18),
                  label: const Text('ボリュームを追加'),
                ),
              ],
            ),
            if (_volumeRows.isEmpty)
              const Text(
                '追加されたボリュームはありません',
                style: TextStyle(fontSize: 12, color: AppColors.textMuted),
              ),
            for (var i = 0; i < _volumeRows.length; i++) ...[
              const SizedBox(height: 8),
              Row(
                children: [
                  Expanded(
                    child: TextField(
                      controller: _volumeRows[i].controller,
                      autocorrect: false,
                      decoration: const InputDecoration(
                        labelText: 'ホストパス:コンテナパス',
                        hintText: '/data/game:/data',
                        isDense: true,
                      ),
                    ),
                  ),
                  IconButton(
                    tooltip: '削除',
                    visualDensity: VisualDensity.compact,
                    onPressed: () {
                      setState(() {
                        final removed = _volumeRows.removeAt(i);
                        removed.dispose();
                      });
                    },
                    icon: const Icon(
                      Icons.delete_outline_rounded,
                      color: AppColors.error,
                    ),
                  ),
                ],
              ),
            ],
          ],
        ),
      ),
    );
  }

  Widget _buildStep3Config(List<HostNode> hosts) {
    final template = _selectedTemplate;
    if (template == null) return const SizedBox.shrink();

    final hostName = hosts
        .where((h) => h.id == _selectedHostId)
        .map((h) => h.name)
        .firstOrNull;
    final dynamicFields = template.configFields.where((f) {
      if (template.isCustomDocker &&
          (f.key == 'dockerImage' || f.key == 'startupCommand')) {
        return false;
      }
      return true;
    }).toList();

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (dynamicFields.isNotEmpty) ...[
          Card(
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(
                    'ゲーム固有設定',
                    style: Theme.of(context).textTheme.titleMedium,
                  ),
                  const SizedBox(height: 12),
                  ...dynamicFields.map(_buildDynamicField),
                ],
              ),
            ),
          ),
          const SizedBox(height: 14),
        ],

        // Whitelist card
        Card(
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  secondary: const Icon(
                    Icons.verified_user_outlined,
                    color: AppColors.primary,
                  ),
                  title: const Text('ホワイトリストを有効にする'),
                  subtitle: Text(
                    template.supportsWhitelist
                        ? '登録したプレイヤーのみ参加を許可します'
                        : 'このテンプレートは任意設定です（作成後に変更可）',
                    style: const TextStyle(fontSize: 12),
                  ),
                  value: _whitelistEnabled,
                  onChanged: (val) {
                    setState(() {
                      _whitelistEnabled = val;
                    });
                  },
                ),
                if (_whitelistEnabled) ...[
                  const SizedBox(height: 8),
                  TextField(
                    controller: _whitelistController,
                    decoration: const InputDecoration(
                      labelText: '初期許可プレイヤー（カンマ区切り・任意）',
                      hintText: '例: Steve_JP, Alex_K',
                      prefixIcon: Icon(Icons.group_add_outlined),
                    ),
                  ),
                ],
              ],
            ),
          ),
        ),
        const SizedBox(height: 14),

        // Auto-Sleep card
        Card(
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  secondary: const Icon(
                    Icons.bedtime_rounded,
                    color: AppColors.sleeping,
                  ),
                  title: const Text('自動スリープ（省コスト）'),
                  subtitle: const Text(
                    'プレイヤーが0人の状態が続くと自動的にスリープへ移行します',
                    style: TextStyle(fontSize: 12),
                  ),
                  value: _autoSleep.enabled,
                  onChanged: (enabled) {
                    setState(() {
                      _autoSleep = _autoSleep.copyWith(enabled: enabled);
                    });
                  },
                ),
                if (_autoSleep.enabled) ...[
                  Row(
                    children: [
                      const Text(
                        'アイドル待機時間',
                        style: TextStyle(
                          fontSize: 13,
                          color: AppColors.textSecondary,
                        ),
                      ),
                      const Spacer(),
                      Text(
                        '${_autoSleep.idleMinutes} 分',
                        style: const TextStyle(
                          fontWeight: FontWeight.w700,
                          color: AppColors.primary,
                        ),
                      ),
                    ],
                  ),
                  Slider(
                    value: _autoSleep.idleMinutes.clamp(5, 120).toDouble(),
                    min: 5,
                    max: 120,
                    divisions: 23,
                    label: '${_autoSleep.idleMinutes}分',
                    onChanged: (val) {
                      setState(() {
                        _autoSleep = _autoSleep.copyWith(
                          idleMinutes: val.round(),
                        );
                      });
                    },
                  ),
                  SwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    title: const Text('夜間スケジュール停止'),
                    subtitle: const Text(
                      '指定時間帯はサーバーを自動スリープ状態にします',
                      style: TextStyle(fontSize: 12),
                    ),
                    value: _autoSleep.scheduleEnabled,
                    onChanged: (val) {
                      setState(() {
                        _autoSleep = _autoSleep.copyWith(scheduleEnabled: val);
                      });
                    },
                  ),
                  if (_autoSleep.scheduleEnabled)
                    Row(
                      children: [
                        Expanded(
                          child: _buildHourSelect(
                            label: '開始時刻',
                            value: _autoSleep.sleepStartHour.clamp(0, 23),
                            onChanged: (hour) {
                              setState(() {
                                _autoSleep = _autoSleep.copyWith(
                                  sleepStartHour: hour,
                                );
                              });
                            },
                          ),
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: _buildHourSelect(
                            label: '終了時刻',
                            value: _autoSleep.sleepEndHour.clamp(0, 23),
                            onChanged: (hour) {
                              setState(() {
                                _autoSleep = _autoSleep.copyWith(
                                  sleepEndHour: hour,
                                );
                              });
                            },
                          ),
                        ),
                      ],
                    ),
                ],
              ],
            ),
          ),
        ),
        const SizedBox(height: 14),

        // Summary Card
        Card(
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(AppTheme.cardRadius),
            side: BorderSide(color: AppColors.primary.withValues(alpha: 0.4)),
          ),
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  '構成サマリー',
                  style: Theme.of(context).textTheme.titleMedium,
                ),
                const SizedBox(height: 10),
                _SummaryRow(label: 'テンプレート', value: template.name),
                _SummaryRow(label: 'サーバー名', value: _nameController.text.trim()),
                if (hostName != null)
                  _SummaryRow(label: '配置ホスト', value: hostName),
                _SummaryRow(
                  label: 'ポート / プロトコル',
                  value:
                      '${_portController.text.trim()} / ${template.protocol.toUpperCase()}',
                ),
                _SummaryRow(label: '最大プレイヤー', value: '$_maxPlayers 人'),
                _SummaryRow(
                  label: 'リソース',
                  value:
                      '${formatMemoryMb(_memoryLimitMb)} / ${formatCpuCores(_cpuLimitCores)}',
                ),
                if (template.isCustomDocker)
                  _SummaryRow(
                    label: 'Dockerイメージ',
                    value:
                        '${_dockerImageController.text.trim()}:${_dockerTagController.text.trim().isEmpty ? "latest" : _dockerTagController.text.trim()}',
                  ),
                _SummaryRow(
                  label: '自動スリープ',
                  value: _autoSleep.enabled
                      ? '${_autoSleep.idleMinutes}分後${_autoSleep.scheduleEnabled ? " + 夜間停止" : ""}'
                      : '無効',
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildDynamicField(ConfigFieldSpec field) {
    final currentValue = _configValues[field.key] ?? field.defaultValue;
    Widget control;

    switch (field.type) {
      case 'bool':
        final checked = currentValue.toLowerCase() == 'true';
        control = SwitchListTile(
          contentPadding: EdgeInsets.zero,
          title: Text(field.label),
          subtitle: field.description.isNotEmpty
              ? Text(field.description, style: const TextStyle(fontSize: 12))
              : null,
          value: checked,
          onChanged: (next) {
            setState(() {
              _configValues[field.key] = next.toString();
            });
          },
        );
        break;
      case 'select':
        final options = field.options ?? const <String>[];
        final selected = options.contains(currentValue)
            ? currentValue
            : (options.isNotEmpty ? options.first : '');
        control = Padding(
          padding: const EdgeInsets.only(bottom: 12),
          child: InputDecorator(
            decoration: InputDecoration(
              labelText: field.label,
              helperText: field.description.isNotEmpty
                  ? field.description
                  : null,
              contentPadding: const EdgeInsets.symmetric(
                horizontal: 12,
                vertical: 6,
              ),
            ),
            child: DropdownButtonHideUnderline(
              child: DropdownButton<String>(
                value: selected.isEmpty ? null : selected,
                isExpanded: true,
                isDense: true,
                dropdownColor: AppColors.surfaceHigh,
                items: options.map((opt) {
                  return DropdownMenuItem<String>(value: opt, child: Text(opt));
                }).toList(),
                onChanged: (next) {
                  if (next != null) {
                    setState(() {
                      _configValues[field.key] = next;
                    });
                  }
                },
              ),
            ),
          ),
        );
        break;
      case 'int':
      case 'string':
      default:
        final controller = _fieldControllers.putIfAbsent(
          field.key,
          () => TextEditingController(text: currentValue),
        );
        control = Padding(
          padding: const EdgeInsets.only(bottom: 12),
          child: TextField(
            controller: controller,
            keyboardType: field.type == 'int'
                ? TextInputType.number
                : TextInputType.text,
            inputFormatters: field.type == 'int' ? AsciiInput.digits : null,
            decoration: InputDecoration(
              labelText: field.label,
              helperText: field.description.isNotEmpty
                  ? field.description
                  : null,
            ),
            onChanged: (val) {
              _configValues[field.key] = val;
            },
          ),
        );
        break;
    }

    return control;
  }

  Widget _buildHourSelect({
    required String label,
    required int value,
    required ValueChanged<int> onChanged,
  }) {
    return InputDecorator(
      decoration: InputDecoration(
        labelText: label,
        contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
      ),
      child: DropdownButtonHideUnderline(
        child: DropdownButton<int>(
          value: value,
          isExpanded: true,
          isDense: true,
          dropdownColor: AppColors.surfaceHigh,
          items: List.generate(24, (hour) {
            return DropdownMenuItem<int>(
              value: hour,
              child: Text('${hour.toString().padLeft(2, '0')}:00'),
            );
          }),
          onChanged: (next) {
            if (next != null) onChanged(next);
          },
        ),
      ),
    );
  }

  Widget _buildBottomBar() {
    return Container(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 16),
      decoration: const BoxDecoration(
        color: AppColors.surface,
        border: Border(top: BorderSide(color: AppColors.border)),
      ),
      child: SafeArea(
        top: false,
        child: _step < 2
            ? Row(
                children: [
                  if (_step > 0) ...[
                    OutlinedButton.icon(
                      onPressed: _submitting ? null : _goBack,
                      icon: const Icon(Icons.arrow_back_rounded, size: 18),
                      label: const Text('戻る'),
                    ),
                    const SizedBox(width: 10),
                  ],
                  Expanded(
                    child: FilledButton.icon(
                      onPressed: _submitting ? null : _goNext,
                      icon: const Icon(Icons.arrow_forward_rounded, size: 18),
                      label: const Text('次へ'),
                    ),
                  ),
                ],
              )
            : Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Row(
                    children: [
                      OutlinedButton.icon(
                        onPressed: _submitting ? null : _goBack,
                        icon: const Icon(Icons.arrow_back_rounded, size: 18),
                        label: const Text('戻る'),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: OutlinedButton(
                          onPressed: _submitting
                              ? null
                              : () => _submit(autoStart: false),
                          child: const Text('作成のみ'),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  SizedBox(
                    width: double.infinity,
                    child: FilledButton.icon(
                      onPressed: _submitting
                          ? null
                          : () => _submit(autoStart: true),
                      icon: _submitting
                          ? const SizedBox(
                              width: 18,
                              height: 18,
                              child: CircularProgressIndicator(
                                strokeWidth: 2,
                                color: AppColors.bg,
                              ),
                            )
                          : const Icon(Icons.rocket_launch_rounded),
                      label: const Text('作成して起動'),
                    ),
                  ),
                ],
              ),
      ),
    );
  }
}

class _WizardStepIndicator extends StatelessWidget {
  const _WizardStepIndicator({required this.currentStep});

  final int currentStep;

  @override
  Widget build(BuildContext context) {
    const steps = ['テンプレート', 'リソース', '詳細・起動'];
    return Container(
      color: AppColors.bg,
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
      child: Row(
        children: List.generate(steps.length * 2 - 1, (idx) {
          if (idx.isOdd) {
            final lineStep = idx ~/ 2;
            final completed = currentStep > lineStep;
            return Expanded(
              child: Container(
                height: 2,
                margin: const EdgeInsets.symmetric(horizontal: 6),
                color: completed ? AppColors.primary : AppColors.border,
              ),
            );
          }
          final stepIndex = idx ~/ 2;
          final isActive = stepIndex == currentStep;
          final isDone = stepIndex < currentStep;
          final bgColor = isDone
              ? AppColors.running
              : (isActive ? AppColors.primary : AppColors.surfaceHigh);
          return Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                width: 24,
                height: 24,
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  color: bgColor,
                  shape: BoxShape.circle,
                ),
                child: isDone
                    ? const Icon(
                        Icons.check_rounded,
                        size: 14,
                        color: AppColors.bg,
                      )
                    : Text(
                        '${stepIndex + 1}',
                        style: TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w700,
                          color: isActive
                              ? AppColors.bg
                              : AppColors.textSecondary,
                        ),
                      ),
              ),
              const SizedBox(width: 6),
              Text(
                steps[stepIndex],
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: isActive ? FontWeight.w700 : FontWeight.w500,
                  color: isActive
                      ? AppColors.textPrimary
                      : AppColors.textSecondary,
                ),
              ),
            ],
          );
        }),
      ),
    );
  }
}

class _TemplateCard extends StatelessWidget {
  const _TemplateCard({
    required this.template,
    required this.selected,
    required this.onTap,
  });

  final GameTemplate template;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final accent = templateAccentColor(template.category, template.iconKey);
    return Card(
      clipBehavior: Clip.antiAlias,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(AppTheme.cardRadius),
        side: BorderSide(
          color: selected ? AppColors.primary : AppColors.border,
          width: selected ? 1.8 : 1,
        ),
      ),
      color: selected
          ? AppColors.primary.withValues(alpha: 0.08)
          : AppColors.surface,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.all(14),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              GameIconBadge(
                iconKey: template.iconKey,
                category: template.category,
                size: 46,
                iconSize: 24,
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Expanded(
                          child: Text(
                            template.name,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              fontSize: 15,
                              fontWeight: FontWeight.w700,
                              color: AppColors.textPrimary,
                            ),
                          ),
                        ),
                        if (selected)
                          const Icon(
                            Icons.check_circle_rounded,
                            size: 18,
                            color: AppColors.primary,
                          ),
                      ],
                    ),
                    const SizedBox(height: 4),
                    Text(
                      template.description,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 12,
                        color: AppColors.textSecondary,
                      ),
                    ),
                    const SizedBox(height: 8),
                    Wrap(
                      spacing: 6,
                      runSpacing: 4,
                      children: [
                        _TagPill(
                          label: categoryLabel(template.category),
                          color: accent,
                        ),
                        _TagPill(
                          label:
                              '${template.protocol.toUpperCase()} :${template.defaultPort}',
                          color: AppColors.textSecondary,
                        ),
                        _TagPill(
                          label:
                              '推奨 ${formatMemoryMb(template.recommendedMemoryMb)}',
                          color: AppColors.textSecondary,
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _TagPill extends StatelessWidget {
  const _TagPill({required this.label, required this.color});

  final String label;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.13),
        borderRadius: BorderRadius.circular(7),
      ),
      child: Text(
        label,
        style: TextStyle(
          fontSize: 10.5,
          fontWeight: FontWeight.w600,
          color: color,
        ),
      ),
    );
  }
}

class _SummaryRow extends StatelessWidget {
  const _SummaryRow({required this.label, required this.value});

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: 124,
            child: Text(
              label,
              style: const TextStyle(
                fontSize: 12.5,
                color: AppColors.textSecondary,
              ),
            ),
          ),
          Expanded(
            child: Text(
              value,
              textAlign: TextAlign.end,
              style: const TextStyle(
                fontSize: 12.5,
                fontWeight: FontWeight.w600,
                color: AppColors.textPrimary,
              ),
            ),
          ),
        ],
      ),
    );
  }
}
