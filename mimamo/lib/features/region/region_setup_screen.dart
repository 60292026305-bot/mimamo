/// Watcheeの居住地域を設定する画面。
///
/// 都道府県・市区町村の階層ピッカーを提供し、
/// [RegionService] を通じて Firestore に保存する。
/// Requirements 4.1, 4.3, 4.4 に基づく。
library;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/mimamo_colors.dart';
import '../../models/region.dart';
import '../../services/region_service.dart';
import '../../core/errors.dart';
import 'region_provider.dart';

/// 地域設定画面。
///
/// - 都道府県ドロップダウン
/// - 都道府県選択後に市区町村ドロップダウンを表示（階層ピッカー）
/// - 「保存する」ボタン（両方選択されるまで無効）Requirements 4.3
/// - 「後で設定する」リンクボタン（スキップ時は no_region を設定）Requirements 4.4
class RegionSetupScreen extends ConsumerStatefulWidget {
  /// WatcheeのFirestore ドキュメントID。
  final String watcheeId;

  /// 設定完了またはスキップ後に呼び出されるコールバック。
  final VoidCallback onComplete;

  /// テスト用にサービスを直接注入する場合に使用する（省略時は Provider から取得）。
  final RegionService? regionServiceOverride;

  const RegionSetupScreen({
    super.key,
    required this.watcheeId,
    required this.onComplete,
    this.regionServiceOverride,
  });

  @override
  ConsumerState<RegionSetupScreen> createState() => _RegionSetupScreenState();
}

class _RegionSetupScreenState extends ConsumerState<RegionSetupScreen> {
  // ────────────────────────────────────────
  // 状態
  // ────────────────────────────────────────

  /// 都道府県リストの読み込み状態。
  bool _loadingPrefectures = true;

  /// 市区町村リストの読み込み状態。
  bool _loadingMunicipalities = false;

  /// 読み込んだ都道府県リスト。
  List<PrefectureData> _prefectures = [];

  /// 選択中の都道府県。
  PrefectureData? _selectedPrefecture;

  /// 読み込んだ市区町村リスト。
  List<MunicipalityData> _municipalities = [];

  /// 選択中の市区町村。
  MunicipalityData? _selectedMunicipality;

  // ────────────────────────────────────────
  // サービス取得
  // ────────────────────────────────────────

  /// テスト用オーバーライドがあればそちらを、なければ Provider から取得する。
  RegionService get _regionService =>
      widget.regionServiceOverride ?? ref.read(regionServiceProvider);

  // ────────────────────────────────────────
  // ライフサイクル
  // ────────────────────────────────────────

  @override
  void initState() {
    super.initState();
    _loadPrefectures();
  }

  // ────────────────────────────────────────
  // データ読み込み
  // ────────────────────────────────────────

  /// アセットから都道府県リストを非同期で読み込む。
  Future<void> _loadPrefectures() async {
    setState(() {
      _loadingPrefectures = true;
    });

    try {
      final prefectures = await _regionService.loadPrefectures();
      if (mounted) {
        setState(() {
          _prefectures = prefectures;
          _loadingPrefectures = false;
        });
      }
    } on RegionException catch (e) {
      if (mounted) {
        setState(() => _loadingPrefectures = false);
        _showError(e.message);
      }
    } catch (e) {
      if (mounted) {
        setState(() => _loadingPrefectures = false);
        _showError('都道府県リストの読み込みに失敗しました。');
      }
    }
  }

  /// 選択した都道府県に対応する市区町村リストを読み込む。
  Future<void> _loadMunicipalities(String prefectureCode) async {
    setState(() {
      _loadingMunicipalities = true;
      _municipalities = [];
      _selectedMunicipality = null;
    });

    try {
      final municipalities =
          await _regionService.loadMunicipalities(prefectureCode);
      if (mounted) {
        setState(() {
          _municipalities = municipalities;
          _loadingMunicipalities = false;
        });
      }
    } on RegionException catch (e) {
      if (mounted) {
        setState(() => _loadingMunicipalities = false);
        _showError(e.message);
      }
    } catch (e) {
      if (mounted) {
        setState(() => _loadingMunicipalities = false);
        _showError('市区町村リストの読み込みに失敗しました。');
      }
    }
  }

  // ────────────────────────────────────────
  // アクション
  // ────────────────────────────────────────

  /// 都道府県が選択されたときの処理。
  void _onPrefectureChanged(PrefectureData? value) {
    if (value == null) return;
    setState(() {
      _selectedPrefecture = value;
      _selectedMunicipality = null;
      _municipalities = [];
    });
    _loadMunicipalities(value.code);
  }

  /// 市区町村が選択されたときの処理。
  void _onMunicipalityChanged(MunicipalityData? value) {
    setState(() {
      _selectedMunicipality = value;
    });
  }

  /// 「保存する」ボタンが押されたときの処理。
  ///
  /// バリデーションを行い、[RegionSetupNotifier.saveRegion] を呼び出す。
  /// 成功後は [onComplete] を呼び出す。
  Future<void> _onSave() async {
    // バリデーション（Requirements 4.3）
    if (_selectedPrefecture == null || _selectedMunicipality == null) {
      _showError('都道府県と市区町村の両方を選択してください。');
      return;
    }

    final region = Region(
      prefectureCode: _selectedPrefecture!.code,
      prefectureName: _selectedPrefecture!.name,
      municipalityCode: _selectedMunicipality!.code,
      municipalityName: _selectedMunicipality!.name,
    );

    await ref
        .read(regionSetupNotifierProvider.notifier)
        .saveRegion(widget.watcheeId, region);
  }

  /// 「後で設定する」が押されたときの処理。
  ///
  /// [RegionSetupNotifier.skipRegion] を呼び出してから [onComplete] を呼び出す。
  /// SafetyStatus が "no_region" に設定される（Requirements 4.4）。
  Future<void> _onSkip() async {
    await ref
        .read(regionSetupNotifierProvider.notifier)
        .skipRegion(widget.watcheeId);
  }

  // ────────────────────────────────────────
  // 状態変化の監視
  // ────────────────────────────────────────

  /// [RegionSetupNotifier] の状態変化に応じてUIを更新する。
  void _handleSetupState(RegionSetupState state) {
    if (state is RegionSetupSaved || state is RegionSetupSkipped) {
      widget.onComplete();
    } else if (state is RegionSetupError) {
      _showError(state.message);
      ref.read(regionSetupNotifierProvider.notifier).reset();
    }
  }

  // ────────────────────────────────────────
  // ユーティリティ
  // ────────────────────────────────────────

  /// SnackBar でエラーメッセージを表示する。
  void _showError(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(message),
        backgroundColor: Theme.of(context).colorScheme.error,
        behavior: SnackBarBehavior.floating,
      ),
    );
  }

  // ────────────────────────────────────────
  // UI ヘルパー
  // ────────────────────────────────────────

  /// 「保存する」ボタンを有効にするかどうか。
  ///
  /// 都道府県・市区町村がともに選択されていて、処理中でない場合に有効。
  /// Requirements 4.3: 両方選択されるまで保存ボタンを無効化する。
  bool _canSave(RegionSetupState setupState) =>
      _selectedPrefecture != null &&
      _selectedMunicipality != null &&
      setupState is! RegionSetupLoading;

  // ────────────────────────────────────────
  // ビルド
  // ────────────────────────────────────────

  @override
  Widget build(BuildContext context) {
    final setupState = ref.watch(regionSetupNotifierProvider);

    // 状態変化を副作用として処理
    ref.listen<RegionSetupState>(regionSetupNotifierProvider, (_, next) {
      _handleSetupState(next);
    });

    final isProcessing = setupState is RegionSetupLoading;

    return Scaffold(
      backgroundColor: MimamoColors.background,
      appBar: AppBar(
        title: const Text('居住地域の設定'),
        automaticallyImplyLeading: false,
      ),
      body: SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.symmetric(horizontal: 24.0, vertical: 32.0),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              // ── 説明文 ───────────────────────────────────────────────
              const Text(
                'お住まいの地域を設定してください。',
                style: TextStyle(fontSize: 16.0),
              ),
              const SizedBox(height: 8.0),
              const Text(
                '設定した地域の災害情報をもとに、見守る方へ通知が届きます。',
                style: TextStyle(fontSize: 14.0, color: Colors.black54),
              ),
              const SizedBox(height: 32.0),

              // ── 都道府県ドロップダウン ──────────────────────────────
              _buildPrefectureDropdown(isProcessing),
              const SizedBox(height: 20.0),

              // ── 市区町村ドロップダウン（都道府県選択後に表示）─────────
              if (_selectedPrefecture != null) ...[
                _buildMunicipalityDropdown(isProcessing),
                const SizedBox(height: 32.0),
              ] else
                const SizedBox(height: 32.0),

              // ── 「保存する」ボタン ────────────────────────────────────
              FilledButton(
                onPressed: _canSave(setupState) ? _onSave : null,
                style: FilledButton.styleFrom(
                  padding: const EdgeInsets.symmetric(vertical: 16.0),
                  textStyle: const TextStyle(fontSize: 16.0),
                ),
                child: isProcessing
                    ? const SizedBox(
                        width: 24,
                        height: 24,
                        child: CircularProgressIndicator(
                          strokeWidth: 2.5,
                          color: Colors.white,
                        ),
                      )
                    : const Text('保存する'),
              ),
              const SizedBox(height: 16.0),

              // ── 「後で設定する」リンクボタン ────────────────────────
              // Requirements 4.4: 初期設定時にスキップボタンを表示する
              Center(
                child: TextButton(
                  onPressed: isProcessing ? null : _onSkip,
                  child: isProcessing
                      ? const SizedBox(
                          width: 20,
                          height: 20,
                          child: CircularProgressIndicator(strokeWidth: 2.0),
                        )
                      : const Text('後で設定する'),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  // ────────────────────────────────────────
  // 都道府県ドロップダウン
  // ────────────────────────────────────────

  /// 都道府県ドロップダウンウィジェットを構築する。
  Widget _buildPrefectureDropdown(bool isProcessing) {
    if (_loadingPrefectures) {
      return const Row(
        children: [
          SizedBox(
            width: 20,
            height: 20,
            child: CircularProgressIndicator(strokeWidth: 2.0),
          ),
          SizedBox(width: 12.0),
          Text('読み込み中...'),
        ],
      );
    }

    // Flutter 3.33+ では DropdownButtonFormField の value は非推奨。
    // DropdownMenu を使って動的な選択状態を管理する（Material 3 推奨）。
    return DropdownMenu<PrefectureData>(
      key: ValueKey('prefecture_${_selectedPrefecture?.code ?? "none"}'),
      label: const Text('都道府県'),
      hintText: '都道府県を選択してください',
      initialSelection: _selectedPrefecture,
      expandedInsets: EdgeInsets.zero,
      enabled: !isProcessing && _prefectures.isNotEmpty,
      inputDecorationTheme: const InputDecorationTheme(
        border: OutlineInputBorder(),
        contentPadding: EdgeInsets.symmetric(horizontal: 12.0, vertical: 14.0),
      ),
      dropdownMenuEntries: _prefectures.map((prefecture) {
        return DropdownMenuEntry<PrefectureData>(
          value: prefecture,
          label: prefecture.name,
        );
      }).toList(),
      onSelected: isProcessing ? null : _onPrefectureChanged,
    );
  }

  // ────────────────────────────────────────
  // 市区町村ドロップダウン
  // ────────────────────────────────────────

  /// 市区町村ドロップダウンウィジェットを構築する。
  ///
  /// 都道府県が選択されている場合のみ表示される（Requirements 4.1）。
  Widget _buildMunicipalityDropdown(bool isProcessing) {
    if (_loadingMunicipalities) {
      return const Row(
        children: [
          SizedBox(
            width: 20,
            height: 20,
            child: CircularProgressIndicator(strokeWidth: 2.0),
          ),
          SizedBox(width: 12.0),
          Text('市区町村を読み込み中...'),
        ],
      );
    }

    return DropdownMenu<MunicipalityData>(
      // 都道府県変更時にウィジェットを確実に再構築するためキーを使用する。
      key: ValueKey(
          'municipality_${_selectedPrefecture?.code}_${_selectedMunicipality?.code ?? "none"}'),
      label: const Text('市区町村'),
      hintText: '市区町村を選択してください',
      initialSelection: _selectedMunicipality,
      expandedInsets: EdgeInsets.zero,
      enabled: !isProcessing && _municipalities.isNotEmpty,
      inputDecorationTheme: const InputDecorationTheme(
        border: OutlineInputBorder(),
        contentPadding: EdgeInsets.symmetric(horizontal: 12.0, vertical: 14.0),
      ),
      dropdownMenuEntries: _municipalities.map((municipality) {
        return DropdownMenuEntry<MunicipalityData>(
          value: municipality,
          label: municipality.name,
        );
      }).toList(),
      onSelected: isProcessing ? null : _onMunicipalityChanged,
    );
  }
}
