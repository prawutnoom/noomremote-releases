import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_hbb/common.dart';
import 'package:flutter_hbb/common/widgets/keyboard_shortcuts/page_body.dart';
import 'package:flutter_hbb/common/widgets/server_settings_dialog.dart';
import 'package:flutter_hbb/common/widgets/setting_widgets.dart';
import 'package:flutter_hbb/consts.dart';
import 'package:flutter_hbb/desktop/pages/desktop_keyboard_shortcuts_page.dart';
import 'package:flutter_hbb/desktop/widgets/page_title.dart';
import 'package:flutter_hbb/desktop/widgets/remote_toolbar.dart'
    show EdgeThicknessControl;
import 'package:flutter_hbb/desktop/widgets/tailscale_access.dart';
import 'package:flutter_hbb/models/performance_profile.dart';
import 'package:flutter_hbb/models/platform_model.dart';
import 'package:flutter_hbb/models/shortcut_model.dart';
import 'package:flutter_hbb/models/state_model.dart';
import 'package:flutter_hbb/utils/multi_window_manager.dart';
import 'package:get/get.dart';
import 'package:url_launcher/url_launcher_string.dart';

import '../../common/widgets/dialog.dart';

const double _kContentMaxWidth = 640;
const double _kContentHMargin = 16;
const double _kContentHSubMargin = _kContentHMargin + 33;
const double _kCheckBoxLeftMargin = 10;
const double _kRadioLeftMargin = 10;
const double _kContentFontSize = 14;

/// Everything that can be set, on one page. What is rarely needed stays behind
/// "Advanced settings", and an installed copy asks Windows before it changes
/// anything about who can reach this computer and how.
class DesktopSettingPage extends StatefulWidget {
  final VoidCallback onBack;

  const DesktopSettingPage({Key? key, required this.onBack}) : super(key: key);

  @override
  State<DesktopSettingPage> createState() => _DesktopSettingPageState();
}

class _DesktopSettingPageState extends State<DesktopSettingPage>
    with WidgetsBindingObserver {
  final RxBool _block = false.obs;
  final RxBool _canBeBlocked = false.obs;
  Timer? _videoConnTimer;
  final _scrollController = ScrollController();
  var _advanced = false;
  bool locked = bind.mainIsInstalled();

  final RxBool serviceStop = Get.find<RxBool>(tag: 'stop-service');
  RxBool serviceBtnEnabled = true.obs;

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    super.didChangeAppLifecycleState(state);
    if (state == AppLifecycleState.resumed) {
      shouldBeBlocked(_block, canBeBlocked);
    }
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _videoConnTimer =
        periodic_immediate(Duration(milliseconds: 1000), () async {
      if (!mounted) {
        return;
      }
      final blocked = await canBeBlocked();
      if (!mounted) {
        return;
      }
      _canBeBlocked.value = blocked;
    });
  }

  @override
  void dispose() {
    _videoConnTimer?.cancel();
    WidgetsBinding.instance.removeObserver(this);
    _scrollController.dispose();
    super.dispose();
  }

  Widget _buildBlock({required Widget child}) {
    // check both mouseMoveTime and videoConnCount
    return Obx(() {
      final videoConnBlock =
          _canBeBlocked.value && stateGlobal.videoConnCount > 0;
      return Stack(children: [
        buildRemoteBlock(
          block: _block,
          mask: false,
          use: canBeBlocked,
          child: preventMouseKeyBuilder(
            child: child,
            block: videoConnBlock,
          ),
        ),
        if (videoConnBlock)
          Container(
            color: Colors.black.withOpacity(0.5),
          )
      ]);
    });
  }

  @override
  Widget build(BuildContext context) => Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          PageTitle('Settings', onBack: widget.onBack)
              .paddingOnly(left: 20, top: 16, right: 20, bottom: 8),
          Expanded(
            child: _buildBlock(
              child: SingleChildScrollView(
                controller: _scrollController,
                padding: const EdgeInsets.fromLTRB(20, 0, 20, 20),
                child: ConstrainedBox(
                  constraints:
                      const BoxConstraints(maxWidth: _kContentMaxWidth),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      service(),
                      _Card(title: 'Tailscale access', children: [
                        const TailscaleAccessSettings()
                            .marginSymmetric(horizontal: _kContentHMargin),
                      ]),
                      performance(),
                      _Card(title: 'Language', children: [language()]),
                      keyboardShortcuts(),
                      _advancedButton(),
                      if (_advanced) ...[
                        picture(),
                        sessions(),
                        if (locked) _unlock(),
                        preventMouseKeyBuilder(
                          block: locked,
                          child: Column(
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              children: [security(), network(context)]),
                        ),
                      ],
                      const _About(),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ],
      );

  Widget _advancedButton() => Align(
        alignment: Alignment.centerLeft,
        child: TextButton.icon(
          onPressed: () => setState(() => _advanced = !_advanced),
          icon: Icon(_advanced ? Icons.expand_less : Icons.expand_more),
          label: Text(translate('Advanced settings')),
        ),
      ).marginOnly(top: 12);

  Widget _unlock() => Align(
        alignment: Alignment.centerLeft,
        child: ElevatedButton.icon(
          icon: const Icon(Icons.shield_outlined, size: 18),
          label: Text(translate('Unlock security and network settings')),
          onPressed: () async {
            if (await callMainCheckSuperUserPermission() && mounted) {
              setState(() => locked = false);
            }
          },
        ),
      ).marginOnly(top: 12);

  Widget service() {
    return Obx(() {
      final installed = bind.mainIsInstalled();
      return _Card(title: 'Start with Windows', children: [
        GestureDetector(
          onTap: serviceBtnEnabled.value ? _toggleService : null,
          child: Row(
            children: [
              Checkbox(
                value: !serviceStop.value,
                onChanged:
                    serviceBtnEnabled.value ? (_) => _toggleService() : null,
              ).marginOnly(right: 5),
              Expanded(
                child: Text(translate(installed
                    ? 'Start with Windows, ready for your other computers'
                    : 'Let your other computers connect while this window is open')),
              ),
            ],
          ).marginOnly(left: _kCheckBoxLeftMargin),
        ),
        if (!installed)
          Row(
            children: [
              Expanded(
                child: Text(translate('start-with-windows-needs-install-tip'),
                    style: const TextStyle(color: MyTheme.muted)),
              ),
              const SizedBox(width: 10),
              OutlinedButton(
                onPressed: () async {
                  await rustDeskWinManager.closeAllSubWindows();
                  bind.mainGotoInstall();
                },
                child: Text(translate('Install')),
              ),
            ],
          ).marginOnly(left: _kContentHSubMargin),
      ]);
    });
  }

  void _toggleService() async {
    serviceBtnEnabled.value = false;
    await start_service(serviceStop.value);
    // enable the button after 1 second
    Future.delayed(const Duration(seconds: 1), () {
      serviceBtnEnabled.value = true;
    });
  }

  Widget performance() {
    final current = PerformanceProfile.of(
        bind.mainGetUserDefaultOption(key: kOptionImageQuality),
        int.tryParse(bind.mainGetUserDefaultOption(key: kOptionCustomFps)));
    return _Card(title: 'Performance for new computers', children: [
      for (final profile in PerformanceProfile.values)
        _Radio<PerformanceProfile?>(
          context,
          value: profile,
          groupValue: current,
          label: profile.label,
          tip: profile.tip,
          onChanged: (_) async {
            await bind.mainSetUserDefaultOption(
                key: kOptionImageQuality, value: profile.quality);
            await bind.mainSetUserDefaultOption(
                key: kOptionCustomFps, value: profile.fps.toString());
            if (mounted) setState(() {});
          },
        ),
      if (bind.mainHasHwcodec() || bind.mainHasVram())
        _OptionCheckBox(
          context,
          'Hardware acceleration',
          kOptionEnableHwcodec,
          update: (bool v) {
            if (v) {
              bind.mainCheckHwcodec();
            }
          },
        ),
      _OptionCheckBox(context, 'Adaptive bitrate', kOptionEnableAbr),
    ]);
  }

  Widget language() {
    return futureBuilder(future: () async {
      String langs = await bind.mainGetLangs();
      return {'langs': langs};
    }(), hasData: (res) {
      Map<String, String> data = res as Map<String, String>;
      List<dynamic> langsList = jsonDecode(data['langs']!);
      Map<String, String> langsMap = {for (var v in langsList) v[0]: v[1]};
      List<String> keys = langsMap.keys.toList();
      List<String> values = langsMap.values.toList();
      keys.insert(0, defaultOptionLang);
      values.insert(0, translate('Default'));
      String currentKey = bind.mainGetLocalOption(key: kCommConfKeyLang);
      if (!keys.contains(currentKey)) {
        currentKey = defaultOptionLang;
      }
      final isOptFixed = isOptionFixed(kCommConfKeyLang);
      return ComboBox(
        keys: keys,
        values: values,
        initialKey: currentKey,
        onChanged: (key) async {
          await bind.mainSetLocalOption(key: kCommConfKeyLang, value: key);
          reloadAllWindows();
          bind.mainChangeLanguage(lang: key);
        },
        enabled: !isOptFixed,
      ).marginOnly(left: _kContentHMargin);
    });
  }

  Widget keyboardShortcuts() {
    // The bindings JSON (LocalConfig key `keyboard-shortcuts`) holds three
    // flags + the bindings list: {enabled, pass_through, bindings}. When the
    // master is off, the pass-through toggle and the Configure entry are
    // hidden — both are meaningless without an active matcher.
    return StatefulBuilder(builder: (context, setLocalState) {
      final enabled = ShortcutModel.isEnabled();
      return _Card(title: 'Keyboard shortcuts', children: [
        _OptionCheckBox(
          context,
          'Enable keyboard shortcuts in remote session',
          kShortcutLocalConfigKey,
          isServer: false,
          optGetter: ShortcutModel.isEnabled,
          optSetter: (_, v) async {
            await ShortcutModel.setEnabled(v);
            setLocalState(() {});
          },
        ),
        if (enabled) ...[
          _OptionCheckBox(
            context,
            'Pass-through to remote',
            kShortcutLocalConfigKey,
            isServer: false,
            optGetter: ShortcutModel.isPassThrough,
            optSetter: (_, v) async {
              await ShortcutModel.setPassThrough(v);
              setLocalState(() {});
            },
            trailing: const InfoTooltipIcon(tipKey: 'shortcut-passthrough-tip'),
          ),
          const _ShortcutsConfigureRow(),
        ],
      ]);
    });
  }

  Widget picture() {
    Future<void> set(String key, String value) async {
      await bind.mainSetUserDefaultOption(key: key, value: value);
      if (mounted) setState(() {});
    }

    final codecs = ['auto', 'vp8', 'vp9', 'av1'];
    try {
      final Map hardware = jsonDecode(bind.mainSupportedHwdecodings());
      codecs.addAll(['h264', 'h265'].where((e) => hardware[e] == true));
    } catch (e) {
      debugPrint("failed to parse supported hwdecodings, err=$e");
    }
    final scroll = bind.mainGetUserDefaultOption(key: kOptionScrollStyle);
    return _Card(title: 'Picture', children: [
      _choice(
          'View style',
          {
            kRemoteViewStyleFill: translate('Fill the window'),
            kRemoteViewStyleAdaptive: translate('Scale adaptive'),
            kRemoteViewStyleOriginal: translate('Scale original'),
          },
          kOptionViewStyle,
          set),
      _choice(
          'Scroll style',
          {
            kRemoteScrollStyleAuto: translate('ScrollAuto'),
            kRemoteScrollStyleBar: translate('Scrollbar'),
            kRemoteScrollStyleEdge: translate('ScrollEdge'),
          },
          kOptionScrollStyle,
          set),
      if (scroll == kRemoteScrollStyleEdge)
        EdgeThicknessControl(
          value: double.tryParse(bind.mainGetUserDefaultOption(
                  key: kOptionEdgeScrollEdgeThickness)) ??
              100.0,
          onChanged: (value) =>
              set(kOptionEdgeScrollEdgeThickness, value.round().toString()),
        ),
      _choice(
          'Codec',
          {
            for (final codec in codecs)
              codec: codec == 'auto' ? translate('Auto') : codec.toUpperCase()
          },
          kOptionCodecPreference,
          set),
      _defaultCheckBox('True color (4:4:4)', kOptionI444),
      // though this is related to GUI, but opengl problem affects all users, so put in config rather than local
      Tooltip(
        message: translate('texture_render_tip'),
        child: _OptionCheckBox(
          context,
          "Use texture rendering",
          kOptionTextureRender,
          optGetter: bind.mainGetUseTextureRender,
          optSetter: (k, v) async =>
              await bind.mainSetLocalOption(key: k, value: v ? 'Y' : 'N'),
        ),
      ),
      if (isWindows)
        Tooltip(
          message: translate('d3d_render_tip'),
          child: _OptionCheckBox(
            context,
            "Use D3D rendering",
            kOptionD3DRender,
            isServer: false,
          ),
        ),
      if (isWindows)
        _OptionCheckBox(
          context,
          'Capture screen using DirectX',
          kOptionDirectxCapture,
        ),
      wallpaper(),
    ]);
  }

  Widget _choice(String label, Map<String, String> choices, String key,
          Future<void> Function(String key, String value) set) =>
      Row(
        children: [
          Expanded(child: Text(translate(label))),
          SizedBox(
            width: 260,
            child: ComboBox(
              keys: choices.keys.toList(),
              values: choices.values.toList(),
              initialKey: bind.mainGetUserDefaultOption(key: key),
              onChanged: (value) => set(key, value),
              enabled: !isOptionFixed(key),
            ),
          ),
        ],
      ).marginOnly(left: _kContentHMargin);

  // What a session with a computer starts with the first time.
  Widget _defaultCheckBox(String label, String key) => _OptionCheckBox(
        context,
        label,
        key,
        optGetter: () => getOtherDefaultSettingOption(key) == 'Y',
        optSetter: (_, v) => setOtherDefaultSettingOption(
            key,
            v
                ? 'Y'
                : (key == kOptionEnableFileCopyPaste ? 'N' : defaultOptionNo)),
      );

  Widget wallpaper() {
    return futureBuilder(future: () async {
      final support = await bind.mainSupportRemoveWallpaper();
      return support;
    }(), hasData: (data) {
      if (data is bool && data == true) {
        bool value = mainGetBoolOptionSync(kOptionAllowRemoveWallpaper);
        return Row(
          children: [
            Flexible(
              child: _OptionCheckBox(
                context,
                'Remove wallpaper during incoming sessions',
                kOptionAllowRemoveWallpaper,
                update: (bool v) {
                  setState(() {});
                },
              ),
            ),
            if (value)
              _CountDownButton(
                text: 'Test',
                second: 5,
                onPressed: () {
                  bind.mainTestWallpaper(second: 5);
                },
              )
          ],
        );
      }

      return Offstage();
    });
  }

  Widget sessions() => _Card(title: 'In a session', children: [
        for (final (label, key) in otherDefaultSettings())
          _defaultCheckBox(label, key),
        Tooltip(
          message: translate('sync-clipboard-between-sessions-tip'),
          child: _OptionCheckBox(
            context,
            'Sync clipboard between sessions',
            kOptionAllowSyncClipboardBetweenSessions,
            isServer: false,
          ),
        ),
        if (isWindows)
          _OptionCheckBox(
            context,
            'Enable Unicode input',
            kOptionAllowUnicodeInput,
            isServer: false,
            trailing: const InfoTooltipIcon(tipKey: 'unicode-input-tip'),
          ),
        _OptionCheckBox(
          context,
          'keep-awake-during-outgoing-sessions-label',
          kOptionKeepAwakeDuringOutgoingSessions,
          isServer: false,
        ),
        _OptionCheckBox(
          context,
          'Open connection in new tab',
          kOptionOpenNewConnInTabs,
          isServer: false,
        ),
        _OptionCheckBox(
          context,
          'Confirm before closing multiple tabs',
          kOptionEnableConfirmClosingTabs,
          isServer: false,
        ),
        if (shouldShowKeyboardModeSetting())
          _choice(
              'Keyboard mode',
              {
                kKeyMapMode: translate('Map mode'),
                kKeyTranslateMode: translate('Translate mode'),
                kKeyLegacyMode: translate('Legacy mode'),
              },
              kOptionKeyboardMode, (key, value) async {
            await bind.mainSetUserDefaultOption(key: key, value: value);
            if (mounted) setState(() {});
          }),
        trackpadSpeed(),
      ]);

  Widget trackpadSpeed() {
    final initSpeed =
        (int.tryParse(bind.mainGetUserDefaultOption(key: kKeyTrackpadSpeed)) ??
            kDefaultTrackpadSpeed);
    final curSpeed = SimpleWrapper(initSpeed);
    void onDebouncer(int v) {
      bind.mainSetUserDefaultOption(
          key: kKeyTrackpadSpeed, value: v.toString());
      // It's better to notify all sessions that the default speed is changed.
      // But it may also be ok to take effect in the next connection.
    }

    return Row(
      children: [
        Expanded(child: Text(translate('Trackpad speed'))),
        SizedBox(
          width: 360,
          child: TrackpadSpeedWidget(
            value: curSpeed,
            onDebouncer: onDebouncer,
          ),
        ),
      ],
    ).marginOnly(left: _kContentHMargin);
  }

  Widget security() {
    final enabled = !locked;
    return _Card(title: 'Security', children: [
      _OptionCheckBox(
        context,
        'Your other computers can only watch, not control',
        kOptionAccessMode,
        enabled: enabled,
        optGetter: () =>
            bind.mainGetOptionSync(key: kOptionAccessMode) == 'view',
        optSetter: (k, v) => bind.mainSetOption(
            key: k, value: v ? 'view' : defaultOptionAccessMode),
      ),
      _OptionCheckBox(context, 'Deny LAN discovery', 'enable-lan-discovery',
          reverse: true, enabled: enabled),
      whitelist(),
      ...autoDisconnect(context),
      _OptionCheckBox(context, 'keep-awake-during-incoming-sessions-label',
          kOptionKeepAwakeDuringIncomingSessions,
          enabled: enabled),
      if (bind.mainIsInstalled())
        _OptionCheckBox(context, 'allow-only-conn-window-open-tip',
            'allow-only-conn-window-open',
            enabled: enabled),
    ]);
  }

  Widget whitelist() {
    bool enabled = !locked;
    // Simple temp wrapper for PR check
    tmpWrapper() {
      RxBool hasWhitelist = whitelistNotEmpty().obs;
      update() async {
        hasWhitelist.value = whitelistNotEmpty();
      }

      onChanged(bool? checked) async {
        changeWhiteList(callback: update);
      }

      final isOptFixed = isOptionFixed(kOptionWhitelist);
      return GestureDetector(
        child: Tooltip(
          message: translate('whitelist_tip'),
          child: Obx(() => Row(
                children: [
                  Checkbox(
                          value: hasWhitelist.value,
                          onChanged: enabled && !isOptFixed ? onChanged : null)
                      .marginOnly(right: 5),
                  Offstage(
                    offstage: !hasWhitelist.value,
                    child: MouseRegion(
                      child: const Icon(Icons.warning_amber_rounded,
                              color: Color.fromARGB(255, 255, 204, 0))
                          .marginOnly(right: 5),
                      cursor: SystemMouseCursors.click,
                    ),
                  ),
                  Expanded(
                      child: Text(
                    translate('Use IP Whitelisting'),
                    style:
                        TextStyle(color: disabledTextColor(context, enabled)),
                  ))
                ],
              )),
        ),
        onTap: enabled
            ? () {
                onChanged(!hasWhitelist.value);
              }
            : null,
      ).marginOnly(left: _kCheckBoxLeftMargin);
    }

    return tmpWrapper();
  }

  List<Widget> autoDisconnect(BuildContext context) {
    TextEditingController controller = TextEditingController();
    update(bool v) => setState(() {});
    RxBool applyEnabled = false.obs;
    return [
      _OptionCheckBox(
          context, 'auto_disconnect_option_tip', kOptionAllowAutoDisconnect,
          update: update, enabled: !locked),
      () {
        bool enabled = option2bool(kOptionAllowAutoDisconnect,
            bind.mainGetOptionSync(key: kOptionAllowAutoDisconnect));
        if (!enabled) applyEnabled.value = false;
        controller.text =
            bind.mainGetOptionSync(key: kOptionAutoDisconnectTimeout);
        final isOptFixed = isOptionFixed(kOptionAutoDisconnectTimeout);
        return Offstage(
          offstage: !enabled,
          child: _SubLabeledWidget(
            context,
            'Timeout in minutes',
            Row(children: [
              SizedBox(
                width: 95,
                child: TextField(
                  controller: controller,
                  enabled: enabled && !locked && !isOptFixed,
                  onChanged: (_) => applyEnabled.value = true,
                  inputFormatters: [
                    FilteringTextInputFormatter.allow(RegExp(
                        r'^([0-9]|[1-9]\d|[1-9]\d{2}|[1-9]\d{3}|[1-5]\d{4}|6[0-4]\d{3}|65[0-4]\d{2}|655[0-2]\d|6553[0-5])$')),
                  ],
                  decoration: const InputDecoration(
                    hintText: '10',
                    contentPadding:
                        EdgeInsets.symmetric(vertical: 12, horizontal: 12),
                  ),
                ).workaroundFreezeLinuxMint().marginOnly(right: 15),
              ),
              Obx(() => ElevatedButton(
                    onPressed:
                        applyEnabled.value && enabled && !locked && !isOptFixed
                            ? () async {
                                applyEnabled.value = false;
                                await bind.mainSetOption(
                                    key: kOptionAutoDisconnectTimeout,
                                    value: controller.text);
                              }
                            : null,
                    child: Text(
                      translate('Apply'),
                    ),
                  ))
            ]),
            enabled: enabled && !locked && !isOptFixed,
          ),
        );
      }(),
    ];
  }

  Widget network(BuildContext context) {
    // Helper function to create network setting ListTiles
    Widget listTile({
      required IconData icon,
      required String title,
      VoidCallback? onTap,
      Widget? trailing,
      bool showTooltip = false,
      String tooltipMessage = '',
    }) {
      final titleWidget = showTooltip
          ? Row(
              children: [
                Tooltip(
                  waitDuration: Duration(milliseconds: 1000),
                  message: translate(tooltipMessage),
                  child: Row(
                    children: [
                      Text(
                        translate(title),
                        style: TextStyle(fontSize: _kContentFontSize),
                      ),
                      SizedBox(width: 5),
                      Icon(
                        Icons.help_outline,
                        size: 14,
                        color: Theme.of(context)
                            .textTheme
                            .titleLarge
                            ?.color
                            ?.withOpacity(0.7),
                      ),
                    ],
                  ),
                ),
              ],
            )
          : Text(
              translate(title),
              style: TextStyle(fontSize: _kContentFontSize),
            );

      return ListTile(
        leading: Icon(icon, color: MyTheme.accent),
        title: titleWidget,
        enabled: !locked,
        onTap: onTap,
        trailing: trailing,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(10),
        ),
        contentPadding: EdgeInsets.symmetric(horizontal: 16),
        minLeadingWidth: 0,
        horizontalTitleGap: 10,
      );
    }

    Widget switchWidget(IconData icon, String title, String tooltipMessage,
            String optionKey) =>
        listTile(
          icon: icon,
          title: title,
          showTooltip: true,
          tooltipMessage: tooltipMessage,
          trailing: Switch(
            value: mainGetBoolOptionSync(optionKey),
            onChanged: locked || isOptionFixed(optionKey)
                ? null
                : (value) {
                    mainSetBoolOption(optionKey, value);
                    setState(() {});
                  },
          ),
        );

    return _Card(title: 'Network', children: [
      listTile(
        icon: Icons.dns_outlined,
        title: 'ID/Relay Server',
        onTap: () => showServerSettings(gFFI.dialogManager, setState),
      ),
      listTile(
        icon: Icons.network_ping_outlined,
        title: 'Socks5/Http(s) Proxy',
        onTap: changeSocks5Proxy,
      ),
      switchWidget(
          Icons.web_asset_outlined,
          'Use WebSocket',
          '${translate('websocket_tip')}\n\n${translate('server-oss-not-support-tip')}',
          kOptionAllowWebSocket),
      futureBuilder(
          future: bind.mainIsUsingPublicServer(),
          hasData: (isUsingPublicServer) {
            if (isUsingPublicServer) {
              return Offstage();
            }
            return Column(
              children: [
                switchWidget(
                    Icons.no_encryption_outlined,
                    'Allow insecure TLS fallback',
                    'allow-insecure-tls-fallback-tip',
                    kOptionAllowInsecureTLSFallback),
                listTile(
                  icon: Icons.lan_outlined,
                  title: 'Disable UDP',
                  showTooltip: true,
                  tooltipMessage:
                      '${translate('disable-udp-tip')}\n\n${translate('server-oss-not-support-tip')}',
                  trailing: Switch(
                    value: bind.mainGetOptionSync(key: kOptionDisableUdp) ==
                        'Y',
                    onChanged: locked || isOptionFixed(kOptionDisableUdp)
                        ? null
                        : (value) async {
                            await bind.mainSetOption(
                                key: kOptionDisableUdp,
                                value: value ? 'Y' : 'N');
                            setState(() {});
                          },
                  ),
                ),
              ],
            );
          }),
      ...directIp(context),
      _OptionCheckBox(context, 'Enable TCP hole punching', kOptionEnableTcpPunch,
          isServer: false),
      _OptionCheckBox(context, 'Enable UDP hole punching', kOptionEnableUdpPunch,
          isServer: false),
      _OptionCheckBox(
          context, 'Enable IPv6 P2P connection', kOptionEnableIpv6Punch,
          isServer: false),
      ...webrtcOptions(context),
    ]);
  }

  List<Widget> directIp(BuildContext context) {
    TextEditingController controller = TextEditingController();
    update(bool v) => setState(() {});
    RxBool applyEnabled = false.obs;
    return [
      _OptionCheckBox(context, 'Enable direct IP access', kOptionDirectServer,
          update: update, enabled: !locked),
      () {
        // Simple temp wrapper for PR check
        tmpWrapper() {
          bool enabled = option2bool(kOptionDirectServer,
              bind.mainGetOptionSync(key: kOptionDirectServer));
          if (!enabled) applyEnabled.value = false;
          controller.text =
              bind.mainGetOptionSync(key: kOptionDirectAccessPort);
          final isOptFixed = isOptionFixed(kOptionDirectAccessPort);
          return Offstage(
            offstage: !enabled,
            child: _SubLabeledWidget(
              context,
              'Port',
              Row(children: [
                SizedBox(
                  width: 95,
                  child: TextField(
                    controller: controller,
                    enabled: enabled && !locked && !isOptFixed,
                    onChanged: (_) => applyEnabled.value = true,
                    inputFormatters: [
                      FilteringTextInputFormatter.allow(RegExp(
                          r'^([0-9]|[1-9]\d|[1-9]\d{2}|[1-9]\d{3}|[1-5]\d{4}|6[0-4]\d{3}|65[0-4]\d{2}|655[0-2]\d|6553[0-5])$')),
                    ],
                    decoration: const InputDecoration(
                      hintText: '21128',
                      contentPadding:
                          EdgeInsets.symmetric(vertical: 12, horizontal: 12),
                    ),
                  ).workaroundFreezeLinuxMint().marginOnly(right: 15),
                ),
                Obx(() => ElevatedButton(
                      onPressed: applyEnabled.value &&
                              enabled &&
                              !locked &&
                              !isOptFixed
                          ? () async {
                              applyEnabled.value = false;
                              await bind.mainSetOption(
                                  key: kOptionDirectAccessPort,
                                  value: controller.text);
                            }
                          : null,
                      child: Text(
                        translate('Apply'),
                      ),
                    ))
              ]),
              enabled: enabled && !locked && !isOptFixed,
            ),
          );
        }

        return tmpWrapper();
      }(),
    ];
  }

  // How long an already-connected relay is held back to give the direct WebRTC
  // attempt a chance to win. It only means anything while WebRTC is on, so it
  // follows the checkbox as an indented sub-option and is hidden outright when
  // the box is clear — the shape `directIp` uses for its port.
  List<Widget> webrtcOptions(BuildContext context) {
    final stored = bind.mainGetLocalOption(key: kOptionRelayFallbackDelay);
    final controller = TextEditingController(text: stored);
    // What the field holds against what is saved. Apply is offered only while
    // the two differ, so an untouched field shows no button at all, and neither
    // does one typed back to its saved value or cleared when nothing was saved
    // — the state an "edited" flag alone would still call dirty.
    final typed = RxString(stored);
    final saved = RxString(stored);
    return [
      _OptionCheckBox(
        context,
        'Enable WebRTC P2P connection',
        kOptionEnableWebrtc,
        isServer: false,
        update: (_) => setState(() {}),
      ),
      () {
        final enabled = mainGetLocalBoolOptionSync(kOptionEnableWebrtc);
        final isOptFixed = isOptionFixed(kOptionRelayFallbackDelay);
        return Offstage(
          offstage: !enabled,
          child: Tooltip(
            message: translate('relay-fallback-delay-tip'),
            child: _SubLabeledWidget(
              context,
              'Relay fallback delay in seconds',
              Row(children: [
                SizedBox(
                  width: 95,
                  child: TextField(
                    controller: controller,
                    enabled: enabled && !isOptFixed,
                    onChanged: (v) => typed.value = v,
                    inputFormatters: [
                      // Seconds, at most one decimal. Clearing the field is
                      // allowed and restores the built-in default.
                      FilteringTextInputFormatter.allow(
                          RegExp(r'^([0-9]|[1-9][0-9])(\.[0-9]?)?$')),
                    ],
                    decoration: const InputDecoration(
                      hintText: '2.5',
                      contentPadding:
                          EdgeInsets.symmetric(vertical: 12, horizontal: 12),
                    ),
                  ).workaroundFreezeLinuxMint().marginOnly(right: 15),
                ),
                Obx(() => Offstage(
                      offstage: typed.value.trim() == saved.value.trim(),
                      child: ElevatedButton(
                        onPressed: enabled &&
                                !isOptFixed &&
                                !typed.value.trim().endsWith('.') &&
                                double.tryParse(typed.value.trim()) != 0
                            ? () async {
                                final v = controller.text.trim();
                                await bind.mainSetLocalOption(
                                    key: kOptionRelayFallbackDelay, value: v);
                                if (controller.text != v) controller.text = v;
                                typed.value = v;
                                saved.value = v;
                              }
                            : null,
                        child: Text(translate('Apply')),
                      ),
                    ))
              ]),
              enabled: enabled && !isOptFixed,
            ),
          ),
        );
      }(),
    ];
  }
}

bool shouldShowKeyboardModeSetting() {
  final supportedInputSources = bind.mainSupportedInputSource();
  if (supportedInputSources.isEmpty) return false;
  try {
    final sources = jsonDecode(supportedInputSources);
    return sources is List &&
        sources.any((source) =>
            source is List &&
            source.isNotEmpty &&
            source.first != 'Input source 2');
  } on FormatException catch (e) {
    debugPrint('Failed to decode supported input sources: $e');
    return false;
  }
}

class _About extends StatelessWidget {
  const _About({Key? key}) : super(key: key);

  @override
  Widget build(BuildContext context) => futureBuilder(
      future: () async {
        return {
          'Version': await bind.mainGetVersion(),
          'Build Date': await bind.mainGetBuildDate(),
          'ID': await bind.mainGetMyId(),
          'Fingerprint': await bind.mainGetFingerprint(),
        };
      }(),
      hasData: (data) => _Card(title: 'About', children: [
            SelectionArea(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  for (final entry in (data as Map<String, String>).entries)
                    if (entry.value.isNotEmpty)
                      Text('${translate(entry.key)}: ${entry.value}')
                        .marginSymmetric(vertical: 2),
                  const SizedBox(height: 8),
                  Text(translate('about-license-tip'),
                      style: const TextStyle(color: MyTheme.muted)),
                  const Text('Copyright © Purslane Tech Pte. Ltd.',
                      style: TextStyle(color: MyTheme.muted)),
                  Row(children: [
                    _link('RustDesk', 'https://github.com/rustdesk/rustdesk'),
                    const SizedBox(width: 16),
                    _link(
                        'AGPL-3.0', 'https://www.gnu.org/licenses/agpl-3.0.html'),
                  ]).marginOnly(top: 6),
                ],
              ),
            ).marginOnly(left: _kContentHMargin),
          ]));

  Widget _link(String text, String url) => InkWell(
      onTap: () => launchUrlString(url),
      child: Text(text,
          style: const TextStyle(
              color: MyTheme.accent, decoration: TextDecoration.underline)));
}

// ignore: non_constant_identifier_names
Widget _Card({required String title, required List<Widget> children}) => Card(
      margin: const EdgeInsets.only(top: 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            translate(title),
            style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w600),
          ).marginOnly(left: _kContentHMargin, bottom: 6),
          ...children
              .map((e) => e.marginOnly(top: 4, right: _kContentHMargin)),
        ],
      ).marginOnly(top: 12, bottom: 12),
    );

// ignore: non_constant_identifier_names
Widget _OptionCheckBox(
  BuildContext context,
  String label,
  String key, {
  Function(bool)? update,
  bool reverse = false,
  bool enabled = true,
  bool isServer = true,
  bool Function()? optGetter,
  Future<void> Function(String, bool)? optSetter,
  // Optional widget rendered between the label and the trailing space.
  Widget? trailing,
}) {
  getOpt() => optGetter != null
      ? optGetter()
      : (isServer
          ? mainGetBoolOptionSync(key)
          : mainGetLocalBoolOptionSync(key));
  bool value = getOpt();
  final isOptFixed = isOptionFixed(key);
  if (reverse) value = !value;
  var ref = value.obs;
  onChanged(option) async {
    if (option != null) {
      if (reverse) option = !option;
      final setter =
          optSetter ?? (isServer ? mainSetBoolOption : mainSetLocalBoolOption);
      await setter(key, option);
      final readOption = getOpt();
      if (reverse) {
        ref.value = !readOption;
      } else {
        ref.value = readOption;
      }
      update?.call(readOption);
    }
  }

  return GestureDetector(
    child: Obx(
      () => Row(
        children: [
          Checkbox(
                  value: ref.value,
                  onChanged: enabled && !isOptFixed ? onChanged : null)
              .marginOnly(right: 5),
          // Without `trailing`, keep the original Expanded(Text) layout.
          if (trailing == null)
            Expanded(
                child: Text(
              translate(label),
              style: TextStyle(color: disabledTextColor(context, enabled)),
            ))
          else ...[
            Flexible(
              child: Text(
                translate(label),
                style: TextStyle(color: disabledTextColor(context, enabled)),
              ),
            ),
            trailing,
            const Spacer(),
          ],
        ],
      ),
    ).marginOnly(left: _kCheckBoxLeftMargin),
    onTap: enabled && !isOptFixed
        ? () {
            onChanged(!ref.value);
          }
        : null,
  );
}

// ignore: non_constant_identifier_names
Widget _Radio<T>(BuildContext context,
    {required T value,
    required T groupValue,
    required String label,
    required Function(T value)? onChanged,
    String? tip}) {
  final onChange2 = onChanged != null
      ? (T? value) {
          if (value != null) {
            onChanged(value);
          }
        }
      : null;
  return GestureDetector(
    child: Row(
      children: [
        Radio<T>(value: value, groupValue: groupValue, onChanged: onChange2),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(translate(label),
                  style: TextStyle(
                      fontSize: _kContentFontSize,
                      color: disabledTextColor(context, onChange2 != null))),
              if (tip != null)
                Text(translate(tip),
                    style: const TextStyle(fontSize: 12, color: MyTheme.muted)),
            ],
          ).marginOnly(left: 5),
        ),
      ],
    ).marginOnly(left: _kRadioLeftMargin),
    onTap: () => onChange2?.call(value),
  );
}

// ignore: non_constant_identifier_names
Widget _SubLabeledWidget(BuildContext context, String label, Widget child,
    {bool enabled = true}) {
  return Row(
    children: [
      Text(
        '${translate(label)}: ',
        style: TextStyle(color: disabledTextColor(context, enabled)),
      ),
      SizedBox(
        width: 10,
      ),
      child,
    ],
  ).marginOnly(left: _kContentHSubMargin);
}

class _CountDownButton extends StatefulWidget {
  _CountDownButton({
    Key? key,
    required this.text,
    required this.second,
    required this.onPressed,
  }) : super(key: key);
  final String text;
  final VoidCallback? onPressed;
  final int second;

  @override
  State<_CountDownButton> createState() => _CountDownButtonState();
}

class _CountDownButtonState extends State<_CountDownButton> {
  bool _isButtonDisabled = false;

  late int _countdownSeconds = widget.second;

  Timer? _timer;

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  void _startCountdownTimer() {
    _timer = Timer.periodic(Duration(seconds: 1), (timer) {
      if (_countdownSeconds <= 0) {
        setState(() {
          _isButtonDisabled = false;
        });
        timer.cancel();
      } else {
        setState(() {
          _countdownSeconds--;
        });
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    return ElevatedButton(
      onPressed: _isButtonDisabled
          ? null
          : () {
              widget.onPressed?.call();
              setState(() {
                _isButtonDisabled = true;
                _countdownSeconds = widget.second;
              });
              _startCountdownTimer();
            },
      child: Text(
        _isButtonDisabled ? '$_countdownSeconds s' : translate(widget.text),
      ),
    );
  }
}

// Tappable row that pushes the shortcut configuration page.
class _ShortcutsConfigureRow extends StatelessWidget {
  const _ShortcutsConfigureRow({Key? key}) : super(key: key);

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: () {
        Navigator.of(context).push(MaterialPageRoute(
          builder: (_) => const DesktopKeyboardShortcutsPage(),
        ));
      },
      child: Row(
        children: [
          Expanded(
            child: Text(translate('Configure shortcuts...')),
          ),
          Icon(Icons.arrow_forward_ios,
                  size: 16, color: disabledTextColor(context, true))
              .marginOnly(right: 4),
        ],
      ).marginOnly(
        left: _kCheckBoxLeftMargin,
        top: 6,
        bottom: 6,
      ),
    );
  }
}

void changeSocks5Proxy() async {
  var socks = await bind.mainGetSocks();

  String proxy = '';
  String proxyMsg = '';
  String username = '';
  String password = '';
  if (socks.length == 3) {
    proxy = socks[0];
    username = socks[1];
    password = socks[2];
  }
  var proxyController = TextEditingController(text: proxy);
  var userController = TextEditingController(text: username);
  var pwdController = TextEditingController(text: password);
  RxBool obscure = true.obs;

  // proxy settings
  // The following option is a not real key, it is just used for custom client advanced settings.
  const String optionProxyUrl = "proxy-url";
  final isOptFixed = isOptionFixed(optionProxyUrl);

  var isInProgress = false;
  gFFI.dialogManager.show((setState, close, context) {
    submit() async {
      setState(() {
        proxyMsg = '';
        isInProgress = true;
      });
      cancel() {
        setState(() {
          isInProgress = false;
        });
      }

      proxy = proxyController.text.trim();
      username = userController.text.trim();
      password = pwdController.text.trim();

      if (proxy.isNotEmpty) {
        String domainPort = proxy;
        if (domainPort.contains('://')) {
          domainPort = domainPort.split('://')[1];
        }
        proxyMsg = translate(await bind.mainTestIfValidServer(
            server: domainPort, testWithProxy: false));
        if (proxyMsg.isEmpty) {
          // ignore
        } else {
          cancel();
          return;
        }
      }
      await bind.mainSetSocks(
          proxy: proxy, username: username, password: password);
      close();
    }

    return CustomAlertDialog(
      title: Text(translate('Socks5/Http(s) Proxy')),
      content: ConstrainedBox(
        constraints: const BoxConstraints(minWidth: 500),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                ConstrainedBox(
                    constraints: const BoxConstraints(minWidth: 140),
                    child: Align(
                        alignment: Alignment.centerRight,
                        child: Row(
                          children: [
                            Text(
                              translate('Server'),
                            ).marginOnly(right: 4),
                            Tooltip(
                              waitDuration: Duration(milliseconds: 0),
                              message: translate("default_proxy_tip"),
                              child: Icon(
                                Icons.help_outline_outlined,
                                size: 16,
                                color: Theme.of(context)
                                    .textTheme
                                    .titleLarge
                                    ?.color
                                    ?.withOpacity(0.5),
                              ),
                            ),
                          ],
                        )).marginOnly(right: 10),
                  ),
                Expanded(
                  child: TextField(
                    decoration: InputDecoration(
                      errorText: proxyMsg.isNotEmpty ? proxyMsg : null,
                      labelText: null,
                      helperText:
                          null,
                      helperMaxLines: null,
                    ),
                    controller: proxyController,
                    autofocus: true,
                    enabled: !isOptFixed,
                  ).workaroundFreezeLinuxMint(),
                ),
              ],
            ).marginOnly(bottom: 8),
            Row(
              children: [
                ConstrainedBox(
                      constraints: const BoxConstraints(minWidth: 140),
                      child: Text(
                        '${translate("Username")}:',
                        textAlign: TextAlign.right,
                      ).marginOnly(right: 10)),
                Expanded(
                  child: TextField(
                    controller: userController,
                    decoration: InputDecoration(
                      labelText: null,
                    ),
                    enabled: !isOptFixed,
                  ).workaroundFreezeLinuxMint(),
                ),
              ],
            ).marginOnly(bottom: 8),
            Row(
              children: [
                ConstrainedBox(
                      constraints: const BoxConstraints(minWidth: 140),
                      child: Text(
                        '${translate("Password")}:',
                        textAlign: TextAlign.right,
                      ).marginOnly(right: 10)),
                Expanded(
                  child: Obx(() => TextField(
                        obscureText: obscure.value,
                        decoration: InputDecoration(
                            labelText: null,
                            suffixIcon: IconButton(
                                onPressed: () => obscure.value = !obscure.value,
                                icon: Icon(obscure.value
                                    ? Icons.visibility_off
                                    : Icons.visibility))),
                        controller: pwdController,
                        enabled: !isOptFixed,
                        maxLength: bind.mainMaxEncryptLen(),
                      ).workaroundFreezeLinuxMint()),
                ),
              ],
            ),
            // NOT use Offstage to wrap LinearProgressIndicator
            if (isInProgress)
              const LinearProgressIndicator().marginOnly(top: 8),
          ],
        ),
      ),
      actions: [
        dialogButton('Cancel', onPressed: close, isOutline: true),
        if (!isOptFixed) dialogButton('OK', onPressed: submit),
      ],
      onSubmit: submit,
      onCancel: close,
    );
  });
}
