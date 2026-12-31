import 'package:bookserver/data/media/media_items.dart';
import 'package:bookserver/i18n/catalog.dart';
import 'package:bookserver/ui/media/media_names.dart';
import 'package:bookserver/ui/player/player_controller.dart';
import 'package:bookserver/ui/player/player_menu.dart';
import 'package:bookserver/ui/player/player_panel.dart';
import 'package:bookserver/ui/player/video_engine.dart';
import 'package:material_ui/material_ui.dart';

/// Opens Info about what plays over the video.
Future<void> showInfoPanel(BuildContext context, PlayerController player) =>
    showPlayerPanel(context, (context) => InfoPanel(player: player));

/// What plays: the file as it is or a conversion and why, the file as the server describes it,
/// what this device decodes of it, how it gets to the display, and at what speed.
class InfoPanel extends StatefulWidget {
  const InfoPanel({super.key, required this.player});

  final PlayerController player;

  @override
  State<InfoPanel> createState() => _InfoPanelState();
}

class _InfoPanelState extends State<InfoPanel> {
  late final Future<DecodeInfo?> _decoding = widget.player.decodeInfo();

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: widget.player,
    builder: (context, _) {
      final player = widget.player;
      final playback = player.playback;
      final file = player.details.file;
      return ListView(
        shrinkWrap: true,
        children: [
          PanelHeading(context.t('player.info_playback')),
          if (playback != null) ...[
            ListTile(
              title: Text(
                context.t(
                  playback.transcoding
                      ? 'player.info_converted'
                      : 'player.info_direct',
                ),
              ),
            ),
            for (final reason in ConversionReason.values)
              if (playback.conversionReasons.contains(reason))
                ListTile(
                  title: Text(
                    context.t(switch (reason) {
                      ConversionReason.quality => 'player.reason_quality',
                      ConversionReason.container => 'player.reason_container',
                      ConversionReason.video => 'player.reason_video',
                      ConversionReason.audio => 'player.reason_audio',
                      ConversionReason.subtitle => 'player.reason_subtitle',
                      ConversionReason.device => 'player.reason_slow',
                    }),
                  ),
                ),
          ],
          if (file != null) ...[
            const Divider(),
            PanelHeading(context.t('player.info_file')),
            ?_row(
              context.t('player.info_format'),
              file.container == null ? null : containerName(file.container!),
            ),
            ?_row(
              context.t('player.info_video'),
              [
                ?resolutionName(file.width, file.height),
                if (file.videoCodec case final codec?) codecName(codec),
                ?file.hdr,
              ].join(' · '),
            ),
            ?_row(
              context.t('player.audio'),
              [
                if (file.audioCodec case final codec?) codecName(codec),
                if (file.channels case final channels?) channelsName(channels),
              ].join(' '),
            ),
            ?_row(context.t('player.info_bitrate'), switch (file.bitrate) {
              final bitrate? => context.t('player.bitrate_mbps', {
                'mbps': context.number((bitrate / 100000).round() / 10),
              }),
              null => null,
            }),
          ],
          const Divider(),
          PanelHeading(context.t('player.info_device')),
          FutureBuilder(
            future: _decoding,
            builder: (context, decoding) => Column(
              children: [
                if (decoding.data case final info?) ...[
                  ?_row(
                    context.t('player.info_picture'),
                    [
                      if ((info.width, info.height) case (final w?, final h?))
                        '$w × $h',
                      if (info.codec case final codec?) codecName(codec),
                    ].join(' · '),
                  ),
                  ?_row(
                    context.t('player.info_decoding'),
                    switch (info.hardware) {
                      final decoder? => context.t('player.decoding_hardware', {
                        'decoder': decoder,
                      }),
                      null => context.t('player.decoding_software'),
                    },
                  ),
                  ?_row(
                    context.t('player.info_display'),
                    switch (info.display) {
                      DisplayOutput.hdr => context.t('player.display_hdr'),
                      DisplayOutput.converted => context.t(
                        'player.display_converted',
                      ),
                      DisplayOutput.sdr => context.t('player.display_sdr'),
                      null => null,
                    },
                  ),
                ],
              ],
            ),
          ),
          ?_row(context.t('player.speed'), rateText(context, player.rate)),
        ],
      );
    },
  );

  /// A line of [label] over [value]; none without a value.
  static Widget? _row(String label, String? value) =>
      value == null || value.isEmpty
      ? null
      : ListTile(title: Text(value), subtitle: Text(label));
}
