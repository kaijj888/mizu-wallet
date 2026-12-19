import '../widgets/sheets.dart';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../core/contracts.dart';
import '../core/gas_estimate.dart';
import '../core/models.dart';
import '../core/move_compiler.dart';
import '../core/sui_api.dart';
import '../l10n/app_localizations.dart';
import '../state/wallet_controller.dart';
import '../theme/app_theme.dart';
import '../widgets/common.dart';
import '../widgets/sign_auth.dart';
import 'contract_editor.dart';
import 'contract_detail.dart';

/// 合约工坊：模板 → 部署 → 调用。
///
/// Sui 的「可编程」是它区别于纯转账链的核心能力，钱包里没有入口，
/// 用户就只能把它当成一个转账工具。这里把链路补齐：
/// 1) 选模板拿源码；2) 在电脑上编译（一条命令）或直接粘贴字节码部署；
/// 3) 部署后自动出现在「我的合约」，可直接调用函数。
/// 合约工坊顶部的「内置编译器状态」条。
///
/// 之前这个信息只在编译失败时才出现（而且文案是「当前 CPU 架构未随包分发
/// Move 编译器」，用户完全不知道该怎么办）。现在直接在首页把状态摊开：
/// 可用就显示 ABI 和能力，不可用就明确说明原因并给出下一步。
class _CompilerStatusStrip extends StatefulWidget {
  const _CompilerStatusStrip({this.onFallback});

  /// 编译器不可用时的兜底动作（去「粘贴字节码部署」）。
  final VoidCallback? onFallback;

  @override
  State<_CompilerStatusStrip> createState() => _CompilerStatusStripState();
}

class _CompilerStatusStripState extends State<_CompilerStatusStrip> {
  MoveCompilerAvailability _status = MoveCompilerAvailability.failed;
  String? _detail;
  bool _checking = true;

  @override
  void initState() {
    super.initState();
    _probe();
  }

  Future<void> _probe() async {
    final compiler = MoveCompiler.instance;
    await compiler.prepare();
    if (!mounted) return;
    setState(() {
      _status = compiler.availability;
      _detail = compiler.lastError;
      _checking = false;
    });
  }

  @override
  Widget build(BuildContext context) {
    final tone = context.tone;
    if (_checking) {
      return Container(
        height: 40,
        alignment: Alignment.center,
        decoration: BoxDecoration(
          color: Colors.white.withValues(alpha: 0.06),
          borderRadius: BorderRadius.circular(AppRadius.sm),
        ),
        child: const SizedBox(
          width: 15,
          height: 15,
          child: CircularProgressIndicator(strokeWidth: 1.8, color: Colors.white54),
        ),
      );
    }

    // 状态条在深色 Hero 上，两套主题都得用常量版语义色，
    // 否则浅色主题下压暗过的红/绿在深蓝底上读不出来。
    final (icon, color, title, subtitle) = switch (_status) {
      MoveCompilerAvailability.ready => (
          Icons.check_circle_rounded,
          tone.heroSuccess,
          context.tr('contract.compilerReady'),
          context.tr('contract.compilerReadySub'),
        ),
      MoveCompilerAvailability.unsupported => (
          Icons.info_outline_rounded,
          tone.heroWarning,
          context.tr('contract.compilerUnsupported'),
          context.tr('contract.compilerUnsupportedSub'),
        ),
      // 32 位架构不是「少发了份库」，而是 Move 虚拟机本身不运行在 32 位上。
      // 文案必须说清原因，并直接给出可行的下一步。
      MoveCompilerAvailability.archUnsupported => (
          Icons.desktop_windows_rounded,
          tone.heroWarning,
          context.tr('contract.compilerArch32'),
          context.tr('contract.compilerArch32Sub'),
        ),
      MoveCompilerAvailability.failed => (
          Icons.error_outline_rounded,
          tone.heroDanger,
          context.tr('contract.compilerFailed'),
          context.tr('contract.compilerFailedSub'),
        ),
    };

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: AppSpace.gap, vertical: 10),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.10),
        borderRadius: BorderRadius.circular(AppRadius.sm),
        border: Border.all(color: color.withValues(alpha: 0.28)),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(icon, size: AppControl.iconMd, color: color),
          const SizedBox(width: AppSpace.tight),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  style: AppType.cardTitle.copyWith(color: tone.heroText),
                ),
                const SizedBox(height: AppSpace.hair),
                Text(
                  subtitle,
                  style: AppType.micro.copyWith(color: tone.heroTextSoft),
                ),
                // 失败时把底层原因摊开，否则用户只看到一句「初始化失败」，
                // 无从判断是存储权限、安装包损坏还是架构不匹配。
                if (_status != MoveCompilerAvailability.ready && _detail != null) ...[
                  const SizedBox(height: AppSpace.hair),
                  Text(
                    _detail!,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: context.mono(10, color: tone.heroTextFaint, height: 1.35),
                  ),
                ],
                // 不可用时必须给出**能做的事**，否则用户只能干瞪眼。
                if (_status != MoveCompilerAvailability.ready && widget.onFallback != null) ...[
                  const SizedBox(height: AppSpace.tight),
                  Pressable(
                    onTap: widget.onFallback!,
                    borderRadius: BorderRadius.circular(AppRadius.sm),
                    child: Container(
                      height: 34,
                      alignment: Alignment.center,
                      decoration: BoxDecoration(
                        color: Colors.white.withValues(alpha: 0.10),
                        borderRadius: BorderRadius.circular(AppRadius.sm),
                        border: Border.all(color: color.withValues(alpha: 0.42)),
                      ),
                      child: FittedBox(
                        fit: BoxFit.scaleDown,
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(Icons.upload_rounded, size: 14, color: tone.heroText),
                            const SizedBox(width: 6),
                            Text(
                              context.tr('contract.useBytecodeInstead'),
                              style: TextStyle(
                                color: tone.heroText,
                                fontWeight: FontWeight.w700,
                                fontSize: 12,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class ContractScreen extends StatefulWidget {
  const ContractScreen({super.key, required this.controller});
  final WalletController controller;

  @override
  State<ContractScreen> createState() => _ContractScreenState();
}

class _ContractScreenState extends State<ContractScreen> {
  List<ContractPackage> packages = [];
  bool loading = true;
  String? error;

  static const _storeKey = 'mizu_contract_packages';

  /// 发布合约的 gas 预算（MIST）。
  ///
  /// 按链上真实 publish 交易估算，不用写死常数
  /// （用户诉求：「gas 预算怎么算的，不能给个估值，根据链上来？」）。
  /// 扫链失败时退回保守兜底值。
  int _publishGasBudgetMist = 20000000;

  @override
  void initState() {
    super.initState();
    load();
    _loadPublishGasBudget();
  }

  /// 按链上真实交易估算发布合约的 gas 预算。
  Future<void> _loadPublishGasBudget() async {
    final estimate = await GasEstimator.instance.estimate(signature: 'publish');
    if (!mounted) return;
    setState(() => _publishGasBudgetMist = estimate.budgetMist);
  }

  Future<void> load() async {
    setState(() {
      loading = true;
      error = null;
    });
    final imported = await _imported();
    List<ContractPackage> discovered = [];
    final address = widget.controller.address;
    if (address != null) {
      discovered = await SuiApi.instance.publishedPackages(address, network: widget.controller.network);
    }
    if (!mounted) return;
    final merged = <String, ContractPackage>{};
    for (final package in discovered) {
      merged[package.id] = package;
    }
    for (final entry in imported.entries) {
      merged.putIfAbsent(entry.key, () => ContractPackage(id: entry.key, name: entry.value));
    }
    setState(() {
      packages = merged.values.toList();
      loading = false;
    });
  }

  Future<Map<String, String>> _imported() async {
    try {
      final preferences = await SharedPreferences.getInstance();
      final raw = preferences.getString(_storeKey);
      if (raw == null || raw.isEmpty) return {};
      final json = jsonDecode(raw) as Map<String, dynamic>;
      return json.map((key, value) => MapEntry(key, value.toString()));
    } catch (_) {
      return {};
    }
  }

  Future<void> _saveImported(String id, String name) async {
    final map = await _imported();
    map[id] = name;
    final preferences = await SharedPreferences.getInstance();
    await preferences.setString(_storeKey, jsonEncode(map));
  }

  @override
  Widget build(BuildContext context) {
    final tone = context.tone;
    return Scaffold(
      appBar: AppBar(
        title: Text(context.tr('contract.workshopTitle')),
        actions: [
          IconButton(
            tooltip: context.tr('contract.whatIsThis'),
            onPressed: _showExplainer,
            icon: const Icon(Icons.help_outline_rounded),
          ),
        ],
      ),
      body: AppBackground(
        child: SafeArea(
          top: false,
          child: RefreshIndicator(
            onRefresh: load,
            color: tone.accent,
            child: ListView(
              physics: const AlwaysScrollableScrollPhysics(parent: BouncingScrollPhysics()),
              padding: const EdgeInsets.fromLTRB(AppSpace.page, AppSpace.hair, AppSpace.page, AppSpace.section),
              children: [
                _hero(),
                const SizedBox(height: AppSpace.section),
                SectionTitle(
                  context.tr('contract.templateLibraryTitle'),
                  subtitle: context.tr('contract.templateLibrarySub'),
                ),
                const SizedBox(height: AppSpace.gap),
                _templateGrid(),
                const SizedBox(height: AppSpace.section),
                SectionTitle(
                  context.tr('contract.myPackagesTitle'),
                  subtitle: context.tr('contract.myPackagesSub'),
                  action: context.tr('common.refresh'),
                  onAction: load,
                ),
                const SizedBox(height: AppSpace.gap),
                _myPackages(),
                const SizedBox(height: AppSpace.section),
                SectionTitle(context.tr('contract.deployTitle')),
                const SizedBox(height: AppSpace.gap),
                _deployCard(),
              ],
            ),
          ),
        ),
      ),
    );
  }

  void _openEditor() {
    Navigator.push(
      context,
      MaterialPageRoute(builder: (_) => ContractEditorScreen(controller: widget.controller)),
    );
  }

  Widget _hero() {
    final tone = context.tone;
    return Container(
      padding: const EdgeInsets.all(AppSpace.insetLoose),
      decoration: BoxDecoration(
        gradient: tone.heroGradient,
        borderRadius: BorderRadius.circular(AppRadius.lg),
        border: Border.all(color: Colors.white.withValues(alpha: 0.08)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                width: 36,
                height: 36,
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  color: Colors.white.withValues(alpha: 0.10),
                  borderRadius: BorderRadius.circular(AppRadius.sm),
                ),
                child: const Icon(Icons.terminal_rounded, color: Colors.white, size: AppControl.iconMd),
              ),
              const SizedBox(width: AppSpace.gap),
              Expanded(
                child: Text(
                  context.tr('contract.heroTitle'),
                  maxLines: 2,
                  style: AppType.sectionTitle.copyWith(color: tone.heroText, height: 1.3),
                ),
              ),
            ],
          ),
          const SizedBox(height: AppSpace.gap),
          Text(
            context.tr('contract.heroSub'),
            style: AppType.body.copyWith(color: tone.heroTextSoft, height: 1.6),
          ),
          const SizedBox(height: AppSpace.gap),
          Row(
            children: [
              Expanded(
                child: Pressable(
                  // 直接进自由编辑器。
                  // 原来这里是「从模板开始」→ 跳模板详情页，但页面下方
                  // 已经有完整的模板库网格，等于**第三个**重复入口
                  // （用户反馈「合约工坊怎么有 2 个」）。
                  // 现在分工明确：
                  //   hero 按钮 → 空白起步自由写
                  //   下方模板库 → 从模板起步
                  onTap: _openEditor,
                  borderRadius: BorderRadius.circular(AppRadius.sm),
                  child: Container(
                    height: AppControl.buttonSm,
                    alignment: Alignment.center,
                    decoration: BoxDecoration(color: AppColors.suiBlue, borderRadius: BorderRadius.circular(AppRadius.sm)),
                    child: FittedBox(
                      fit: BoxFit.scaleDown,
                      child: Text(
                        context.tr('contract.writeYourOwn'),
                        style: TextStyle(color: tone.onPrimary, fontWeight: FontWeight.w800, fontSize: 13),
                      ),
                    ),
                  ),
                ),
              ),
              const SizedBox(width: AppSpace.tight),
              Expanded(
                child: Pressable(
                  onTap: _deployFromBytecode,
                  borderRadius: BorderRadius.circular(AppRadius.sm),
                  child: Container(
                    height: AppControl.buttonSm,
                    alignment: Alignment.center,
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(AppRadius.sm),
                      border: Border.all(color: Colors.white.withValues(alpha: 0.18)),
                    ),
                    child: FittedBox(
                      fit: BoxFit.scaleDown,
                      child: Text(
                        context.tr('contract.pasteBytecode'),
                        style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w700, fontSize: 13),
                      ),
                    ),
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: AppSpace.gap),
          _CompilerStatusStrip(onFallback: _deployFromBytecode),
        ],
      ),
    );
  }

  Widget _templateGrid() {
    // 卡片高度必须跟着系统字号走：固定 aspectRatio 在 1.3x 字号下
    // 会把「名称 + 两行说明」挤出卡片底部（真机上直接是红色溢出条）。
    final scale = MediaQuery.textScalerOf(context).scale(1).clamp(1.0, 1.8);
    final extent = 118 * scale;
    return GridView.builder(
      shrinkWrap: true,
      physics: const NeverScrollableScrollPhysics(),
      gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
        crossAxisCount: 2,
        mainAxisSpacing: AppSpace.gap,
        crossAxisSpacing: AppSpace.gap,
        mainAxisExtent: extent,
      ),
      itemCount: ContractTemplates.all.length,
      itemBuilder: (context, index) {
        final template = ContractTemplates.all[index];
        return GlassCard(
          radius: AppRadius.md,
          padding: const EdgeInsets.all(AppSpace.insetTight),
          onTap: () => _openTemplate(template),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Container(
                width: 38,
                height: 38,
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  color: context.tone.accent.withValues(alpha: 0.12),
                  borderRadius: BorderRadius.circular(AppRadius.sm),
                ),
                child: Icon(
                  templateIconOf(template.id),
                  size: 21,
                  color: context.tone.accent,
                ),
              ),
              Flexible(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      template.name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: AppType.cardTitle.copyWith(color: context.tone.text),
                    ),
                    const SizedBox(height: AppSpace.hair),
                    Flexible(
                      child: Text(
                        template.tagline,
                        maxLines: 3,
                        overflow: TextOverflow.ellipsis,
                        style: AppType.micro.copyWith(color: context.tone.textFaint),
                      ),
                    ),
                  ],
                ),
              ),
              // 「N 个可调参数」提示：让用户知道点进去能调什么，
              // 而不是以为点进去又是一份写死的代码。
              if (ContractTemplates.paramsFor(template.id).isNotEmpty)
                Padding(
                  padding: const EdgeInsets.only(top: 6),
                  child: Row(
                    children: [
                      Icon(Icons.tune_rounded, size: 11, color: context.tone.accent),
                      const SizedBox(width: 3),
                      Text(
                        context.trArgs('contract.templateParamCount', {
                          'count': '${ContractTemplates.paramsFor(template.id).length}',
                        }),
                        style: AppType.micro.copyWith(
                          color: context.tone.accent,
                          fontSize: 9.5,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ],
                  ),
                ),
            ],
          ),
        );
      },
    );
  }

  Widget _myPackages() {
    if (loading) {
      return const Padding(padding: EdgeInsets.symmetric(vertical: AppSpace.section), child: Center(child: CircularProgressIndicator()));
    }
    if (packages.isEmpty) {
      return GlassCard(
        radius: AppRadius.md,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              context.tr('contract.noPackagesTitle'),
              style: AppType.cardTitle.copyWith(color: context.tone.text),
            ),
            const SizedBox(height: AppSpace.hair),
            Text(
              context.tr('contract.noPackagesSub'),
              style: AppType.body.copyWith(color: context.tone.textFaint),
            ),
            const SizedBox(height: AppSpace.gap),
            OutlinedButton.icon(
              onPressed: _importPackage,
              icon: const Icon(Icons.add_link_rounded, size: AppControl.iconSm),
              label: Text(context.tr('contract.importPackageId')),
              style: OutlinedButton.styleFrom(minimumSize: const Size(double.infinity, AppControl.buttonSm)),
            ),
          ],
        ),
      );
    }
    return Column(
      children: [
        for (final package in packages)
          Padding(
            padding: const EdgeInsets.only(bottom: AppSpace.tight),
            child: GlassCard(
              radius: AppRadius.md,
              padding: const EdgeInsets.all(AppSpace.insetTight),
              onTap: () => _openPackage(package),
              child: Row(
                children: [
                  Container(
                    width: 38,
                    height: 38,
                    alignment: Alignment.center,
                    decoration: BoxDecoration(
                      color: context.tone.accent.withValues(alpha: 0.10),
                      borderRadius: BorderRadius.circular(AppRadius.sm),
                    ),
                    child: Icon(Icons.memory_rounded, size: AppControl.iconMd, color: context.tone.accent),
                  ),
                  const SizedBox(width: AppSpace.gap),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          package.name ?? (package.modules.isEmpty ? 'Move Package' : package.modules.first),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: AppType.cardTitle.copyWith(color: context.tone.text),
                        ),
                        const SizedBox(height: AppSpace.hair),
                        Text(
                          shortAddress(package.id, head: 10, tail: 8),
                          style: context.mono(10.5, color: context.tone.textFaint),
                        ),
                      ],
                    ),
                  ),
                  Text(
                    context.trArgs('contract.moduleCount', {'count': '${package.modules.length}'}),
                    style: context.figure(10.5, color: context.tone.textFaint),
                  ),
                  const SizedBox(width: AppSpace.hair),
                  Icon(Icons.chevron_right_rounded, size: AppControl.iconMd, color: context.tone.textFaint),
                ],
              ),
            ),
          ),
        OutlinedButton.icon(
          onPressed: _importPackage,
          icon: const Icon(Icons.add_link_rounded, size: AppControl.iconSm),
          label: Text(context.tr('contract.importPackageId')),
          style: OutlinedButton.styleFrom(minimumSize: const Size(double.infinity, AppControl.buttonSm)),
        ),
      ],
    );
  }

  /// 部署方式：现在手机就能一路走完，CLI 只作为备用。
  Widget _deployCard() {
    final tone = context.tone;
    return GlassCard(
      radius: AppRadius.md,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(Icons.phone_iphone_rounded, size: AppControl.iconSm, color: tone.accent),
              const SizedBox(width: AppSpace.micro),
              Expanded(
                child: Text(
                  context.tr('contract.deployOnPhoneTitle'),
                  style: AppType.cardTitle.copyWith(color: tone.text),
                ),
              ),
            ],
          ),
          const SizedBox(height: AppSpace.tight),
          Text(
            context.tr('contract.deployOnPhoneSub'),
            style: AppType.body.copyWith(color: tone.textFaint),
          ),
          const SizedBox(height: AppSpace.gap),
          Row(
            children: [
              Expanded(
                child: FilledButton.icon(
                  onPressed: _openEditor,
                  icon: const Icon(Icons.edit_note_rounded, size: AppControl.iconSm),
                  label: Text(context.tr('contract.writeAndPublish')),
                  style: FilledButton.styleFrom(minimumSize: const Size(0, AppControl.buttonSm)),
                ),
              ),
            ],
          ),
          const SizedBox(height: AppSpace.gap),
          Row(
            children: [
              Icon(Icons.laptop_mac_rounded, size: AppControl.iconSm, color: tone.textSoft),
              const SizedBox(width: AppSpace.micro),
              Expanded(
                child: Text(
                  context.tr('contract.deployViaCliTitle'),
                  style: AppType.cardTitle.copyWith(color: tone.text),
                ),
              ),
            ],
          ),
          const SizedBox(height: AppSpace.tight),
          Text(
            context.tr('contract.deployViaCliSub'),
            style: AppType.body.copyWith(color: tone.textFaint),
          ),
          const SizedBox(height: AppSpace.gap),
          Container(
            width: double.infinity,
            padding: const EdgeInsets.all(AppSpace.gap),
            decoration: BoxDecoration(color: tone.surfaceAlt, borderRadius: BorderRadius.circular(AppRadius.xs)),
            child: SelectableText(
              'sui move build --dump-bytecode-as-base64',
              style: context.mono(11.2, color: tone.codeText, height: 1.5),
            ),
          ),
          const SizedBox(height: AppSpace.gap),
          Row(
            children: [
              Expanded(
                child: OutlinedButton.icon(
                  onPressed: _deployFromBytecode,
                  icon: const Icon(Icons.upload_rounded, size: AppControl.iconSm),
                  label: Text(context.tr('contract.pasteBytecode')),
                  style: OutlinedButton.styleFrom(minimumSize: const Size(0, AppControl.buttonSm)),
                ),
              ),
            ],
          ),
          const SizedBox(height: AppSpace.micro),
          Text(
            context.tr('contract.deployViaCliNote'),
            style: AppType.micro.copyWith(color: tone.textFaint, height: 1.55),
          ),
        ],
      ),
    );
  }

  /// 打开模板：**先调参数，然后直接进合约编辑器**。
  ///
  /// 旧流程：模板列表 → 模板详情页（自己一套参数 + 编译 + 复制 + 发布）
  ///          → 发布时还要跳到别处。
  /// 问题：模板详情页本质是个「影子编辑器」，跟真正的合约编辑器
  ///      功能重复（用户反馈「我有合约编辑器了，还要那些干嘛」）。
  ///
  /// 新流程：模板列表 → 选模板 → 底部弹窗调几个关键参数
  ///          → 直接进合约编辑器，源码已按参数生成好，可随意改。
  /// 编译 / 发布 / 复制全部在编辑器里做，一处就够。
  Future<void> _openTemplate(MoveTemplate template) async {
    final params = ContractTemplates.paramsFor(template.id);
    final values = await showLiquidSheet<Map<String, String>>(
      context: context,
      isScrollControlled: true,
      builder: (sheetContext) => _TemplateParamSheet(template: template, params: params),
    );
    if (values == null || !mounted) return;

    final source = ContractTemplates.source(template, values: values);
    if (!mounted) return;
    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => ContractEditorScreen(
          controller: widget.controller,
          initialSource: source,
          templateName: template.name,
        ),
      ),
    );
  }

  void _openPackage(ContractPackage package) {
    Navigator.push(
      context,
      MaterialPageRoute(builder: (_) => PackageDetailScreen(controller: widget.controller, package: package)),
    ).then((_) => load());
  }

  Future<void> _importPackage() async {
    final input = TextEditingController();
    final id = await showLiquidSheet<String>(
      context: context,
      isScrollControlled: true,
      builder: (sheetContext) => Padding(
        padding: EdgeInsets.fromLTRB(AppSpace.page, AppSpace.hair, AppSpace.page, MediaQuery.of(sheetContext).viewInsets.bottom + AppSpace.insetLoose),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(context.tr('contract.importPackageTitle'), style: sheetContext.text.titleLarge),
            const SizedBox(height: AppSpace.micro),
            Text(
              context.tr('contract.importPackageSub'),
              style: AppType.body.copyWith(color: context.tone.textFaint),
            ),
            const SizedBox(height: AppSpace.gap),
            TextField(
              controller: input,
              autofocus: true,
              autocorrect: false,
              style: context.mono(12.5),
              decoration: const InputDecoration(hintText: '0x…'),
              onChanged: (_) => setState(() {}),
            ),
            const SizedBox(height: AppSpace.gap),
            FilledButton(
              onPressed: () => Navigator.pop(sheetContext, input.text.trim()),
              style: FilledButton.styleFrom(minimumSize: const Size(double.infinity, AppControl.button)),
              child: Text(context.tr('contract.importAction')),
            ),
          ],
        ),
      ),
    );
    input.dispose();
    if (id == null || id.isEmpty || !mounted) return;
    if (!isSuiAddress(id)) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(context.tr('contract.errBadPackageId'))));
      return;
    }
    final package = await SuiApi.instance.movePackage(id, network: widget.controller.network);
    if (!mounted) return;
    if (package == null) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(context.tr('contract.errPackageNotFound'))));
      return;
    }
    await _saveImported(id, package.modules.isEmpty ? 'Move Package' : package.modules.first);
    await load();
    if (mounted) _openPackage(package);
  }

  Future<void> _deployFromBytecode() async {
    final input = TextEditingController();
    final confirmed = await showLiquidSheet<bool>(
      context: context,
      isScrollControlled: true,
      builder: (sheetContext) => Padding(
        padding: EdgeInsets.fromLTRB(AppSpace.page, AppSpace.hair, AppSpace.page, MediaQuery.of(sheetContext).viewInsets.bottom + AppSpace.insetLoose),
        child: StatefulBuilder(
          builder: (sheetContext, setSheetState) {
            final parsed = CompiledModules.parse(input.text);
            return Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(context.tr('contract.pasteBuildTitle'), style: sheetContext.text.titleLarge),
                const SizedBox(height: AppSpace.micro),
                Text(
                  context.tr('contract.pasteBuildSub'),
                  style: AppType.body.copyWith(color: context.tone.textFaint),
                ),
                const SizedBox(height: AppSpace.gap),
                TextField(
                  controller: input,
                  autofocus: true,
                  maxLines: 6,
                  minLines: 4,
                  style: context.mono(11),
                  decoration: const InputDecoration(hintText: '{"modules":["..."],"dependencies":["0x1","0x2"]}'),
                  onChanged: (_) => setSheetState(() {}),
                ),
                const SizedBox(height: AppSpace.gap),
                Row(
                  children: [
                    Icon(
                      parsed == null ? Icons.error_outline_rounded : Icons.check_circle_outline_rounded,
                      size: AppControl.iconSm,
                      color: parsed == null ? context.tone.textFaint : context.tone.success,
                    ),
                    const SizedBox(width: AppSpace.micro),
                    Expanded(
                      child: Text(
                        parsed == null
                            ? context.tr('contract.awaitingBytecode')
                            : context.trArgs('contract.bytecodeSummary', {
                                'modules': '${parsed.modules.length}',
                                'deps': '${parsed.dependencies.length}',
                              }),
                        style: AppType.micro.copyWith(
                          color: parsed == null ? context.tone.textFaint : context.tone.success,
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: AppSpace.gap),
                FilledButton.icon(
                  onPressed: (parsed == null || parsed.isEmpty) ? null : () => Navigator.pop(sheetContext, true),
                  icon: const Icon(Icons.rocket_launch_rounded, size: AppControl.iconMd),
                  label: Text(context.tr('contract.deployAndSign')),
                  style: FilledButton.styleFrom(minimumSize: const Size(double.infinity, AppControl.button)),
                ),
              ],
            );
          },
        ),
      ),
    );
    final raw = input.text;
    input.dispose();
    if (confirmed != true || !mounted) return;
    final compiled = CompiledModules.parse(raw);
    if (compiled == null || compiled.isEmpty) return;
    await _publish(compiled);
  }

  Future<void> _publish(CompiledModules compiled) async {
    final password = await SignAuth.ask(
      context,
      widget.controller,
      title: context.tr('editor.passwordTitle'),
      subtitle: context.tr('contract.publishPasswordSub'),
      confirmLabel: context.tr('editor.confirmPublish'),
    );
    if (password == null || password.isEmpty || !mounted) return;
    showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (dialogContext) => Dialog(
        child: Padding(
          padding: const EdgeInsets.all(AppSpace.insetLoose),
          child: Row(
            children: [
              const SizedBox(width: AppControl.iconXl, height: AppControl.iconXl, child: CircularProgressIndicator(strokeWidth: 2.4)),
              const SizedBox(width: AppSpace.gap),
              Expanded(child: Text(context.tr('contract.publishing'))),
            ],
          ),
        ),
      ),
    );
    try {
      final digest = await widget.controller.publishMovePackage(
        modules: compiled.modules,
        dependencies: compiled.dependencies.isEmpty ? const ['0x1', '0x2'] : compiled.dependencies,
        password: password,
        // gas 预算按链上同类型交易估算（发布合约要写存储，比 swap 贵）。
        // 之前写死 0.3 SUI，现按链上真实 publish 交易的 p90 动态给。
        gasBudget: BigInt.from(_publishGasBudgetMist),
      );
      String? packageId;
      try {
        packageId = await SuiApi.instance.publishedPackageId(digest, network: widget.controller.network);
      } catch (_) {}
      if (!mounted) return;
      Navigator.pop(context);
      if (packageId != null) await _saveImported(packageId, context.tr('contract.myPackagesTitle'));
      HapticFeedback.mediumImpact();
      await load();
      if (!mounted) return;
      await showDialog<void>(
        context: context,
        builder: (dialogContext) => AlertDialog(
          title: Text(context.tr('contract.publishSuccessTitle')),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                context.tr('contract.publishSuccessSub'),
                style: AppType.body.copyWith(color: context.tone.textSoft),
              ),
              if (packageId != null) ...[
                const SizedBox(height: AppSpace.gap),
                Text('Package ID', style: AppType.micro.copyWith(color: context.tone.textFaint)),
                const SizedBox(height: AppSpace.hair),
                SelectableText(packageId, style: context.mono(11.5)),
              ],
              const SizedBox(height: AppSpace.gap),
              Text('Digest', style: AppType.micro.copyWith(color: context.tone.textFaint)),
              const SizedBox(height: AppSpace.hair),
              SelectableText(digest, style: context.mono(11.5)),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () {
                Clipboard.setData(ClipboardData(text: packageId ?? digest));
                Navigator.pop(dialogContext);
              },
              child: Text(context.tr('common.copy')),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(dialogContext),
              child: Text(context.tr('contract.done')),
            ),
          ],
        ),
      );
    } catch (exception) {
      if (!mounted) return;
      Navigator.pop(context);
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(exception.toString())));
    }
  }

  void _showExplainer() {
    showLiquidSheet<void>(
      context: context,
      isScrollControlled: true,
      builder: (sheetContext) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(AppSpace.page, AppSpace.hair, AppSpace.page, AppSpace.section),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(context.tr('contract.explainerTitle'), style: sheetContext.text.titleLarge),
              const SizedBox(height: AppSpace.gap),
              Text(
                context.tr('contract.explainerBody'),
                style: AppType.body.copyWith(color: context.tone.textSoft, height: 1.65),
              ),
              const SizedBox(height: AppSpace.gap),
              FilledButton(
                onPressed: () => Navigator.pop(sheetContext),
                child: Text(context.tr('contract.gotIt')),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// 模板参数弹层：选模板后先填几个关键参数，再进合约编辑器。
///
/// 用户反馈：「模板只是说方便用户去创建，然后去调用参数，
/// 有几个简单的调用参数可以调」——所以模板要带的不是「源码参数」，
/// 而是**调用这个合约时要填的值**。这里给出每个模板最常用的 2~4 个。
class _TemplateParamSheet extends StatefulWidget {
  const _TemplateParamSheet({required this.template, required this.params});

  final MoveTemplate template;
  final List<TemplateParam> params;

  @override
  State<_TemplateParamSheet> createState() => _TemplateParamSheetState();
}

class _TemplateParamSheetState extends State<_TemplateParamSheet> {
  late final Map<String, TextEditingController> _controllers = {
    for (final p in widget.params) p.key: TextEditingController(text: p.defaultValue),
  };

  @override
  void dispose() {
    for (final c in _controllers.values) {
      c.dispose();
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final tone = context.tone;
    return Padding(
      padding: EdgeInsets.fromLTRB(
        AppSpace.page,
        AppSpace.hair,
        AppSpace.page,
        MediaQuery.of(context).viewInsets.bottom + AppSpace.insetLoose,
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                width: 38,
                height: 38,
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  color: tone.accent.withValues(alpha: 0.12),
                  borderRadius: BorderRadius.circular(AppRadius.sm),
                ),
                child: Icon(templateIconOf(widget.template.id), size: 20, color: tone.accent),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      widget.template.name,
                      style: TextStyle(fontSize: 15, fontWeight: FontWeight.w800, color: tone.text),
                    ),
                    const SizedBox(height: 3),
                    Text(
                      widget.template.tagline,
                      style: AppType.micro.copyWith(color: tone.textFaint),
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 14),
          Text(
            context.tr('contract.templateParamHint'),
            style: AppType.body.copyWith(color: tone.textSoft, height: 1.55),
          ),
          const SizedBox(height: 14),
          Flexible(
            child: SingleChildScrollView(
              child: Column(
                children: [
                  for (final p in widget.params) ...[
                    Align(
                      alignment: Alignment.centerLeft,
                      child: Text(
                        p.label,
                        style: TextStyle(
                          fontSize: 11.5,
                          color: tone.textFaint,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                    const SizedBox(height: 5),
                    TextField(
                      controller: _controllers[p.key],
                      keyboardType: p.isNumber
                          ? const TextInputType.numberWithOptions(decimal: true)
                          : (p.isAddress ? TextInputType.text : TextInputType.text),
                      autocorrect: false,
                      style: const TextStyle(fontSize: 13, fontFamily: 'monospace'),
                      decoration: InputDecoration(
                        isDense: true,
                        hintText: p.isAddress ? '0x…' : p.defaultValue,
                      ),
                    ),
                    const SizedBox(height: 12),
                  ],
                ],
              ),
            ),
          ),
          const SizedBox(height: 4),
          FilledButton.icon(
            onPressed: () {
              final values = <String, String>{
                for (final p in widget.params) p.key: _controllers[p.key]!.text.trim(),
              };
              Navigator.pop(context, values);
            },
            icon: const Icon(Icons.edit_note_rounded, size: 18),
            label: Text(context.tr('contract.templateToEditor')),
            style: FilledButton.styleFrom(minimumSize: const Size(double.infinity, AppControl.button)),
          ),
        ],
      ),
    );
  }
}
