import 'package:flutter/material.dart';
import 'package:get/get.dart';
import 'package:provider/provider.dart';
import 'package:wechat_assets_picker/wechat_assets_picker.dart';

class MediaSendAssetPickerDelegate extends DefaultAssetPickerBuilderDelegate {
  MediaSendAssetPickerDelegate({
    required super.provider,
    required super.initialPermission,
    required this.sendOriginalNotifier,
    super.gridCount,
    super.pickerTheme,
    super.gridThumbnailSize,
    super.previewThumbnailSize,
    super.specialPickerType,
    super.themeColor,
    super.textDelegate,
    super.locale,
  });

  final ValueNotifier<bool> sendOriginalNotifier;

  @override
  Widget bottomActionBar(BuildContext context) {
    final children = <Widget>[
      if (isPermissionLimited) accessLimitedBottomTip(context),
      if (hasBottomActions)
        Container(
          height: bottomActionBarHeight + MediaQuery.paddingOf(context).bottom,
          padding: const EdgeInsets.symmetric(horizontal: 12).copyWith(
            bottom: MediaQuery.paddingOf(context).bottom,
          ),
          color: theme.bottomAppBarTheme.color,
          child: Row(
            children: <Widget>[
              if (isPreviewEnabled) previewButton(context),
              const SizedBox(width: 8),
              Expanded(child: _originalToggle(context)),
              const SizedBox(width: 8),
              _sendButton(context),
            ],
          ),
        ),
    ];

    if (children.isEmpty) {
      return const SizedBox.shrink();
    }

    return Column(
      mainAxisSize: MainAxisSize.min,
      children: children,
    );
  }

  Widget _originalToggle(BuildContext context) {
    return Consumer<DefaultAssetPickerProvider>(
      builder: (context, DefaultAssetPickerProvider p, child) {
        final label = _originalLabel(p.selectedAssets);
        return ValueListenableBuilder<bool>(
          valueListenable: sendOriginalNotifier,
          builder: (context, sendOriginal, _) {
            return InkWell(
              borderRadius: BorderRadius.circular(18),
              onTap: () {
                sendOriginalNotifier.value = !sendOriginal;
              },
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 2, vertical: 6),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    SizedBox(
                      width: 30,
                      height: 30,
                      child: Checkbox(
                        value: sendOriginal,
                        activeColor: const Color(0xFF07C160),
                        materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                        onChanged: (value) {
                          sendOriginalNotifier.value = value ?? false;
                        },
                      ),
                    ),
                    Flexible(
                      child: Text(
                        label,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          color: theme.textTheme.bodyLarge?.color,
                          fontSize: 15,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            );
          },
        );
      },
    );
  }

  Widget _sendButton(BuildContext context) {
    return Consumer<DefaultAssetPickerProvider>(
      builder: (context, DefaultAssetPickerProvider p, child) {
        final isSelectedNotEmpty = p.isSelectedNotEmpty;
        final shouldAllowConfirm =
            isSelectedNotEmpty || p.previousSelectedAssets.isNotEmpty;
        final selectedCount = p.selectedAssets.length;

        return MaterialButton(
          minWidth: 72,
          height: appBarItemHeight,
          padding: const EdgeInsets.symmetric(horizontal: 12),
          color: const Color(0xFF07C160),
          disabledColor: theme.splashColor,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(4),
          ),
          materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
          onPressed: shouldAllowConfirm
              ? () {
                  Navigator.maybeOf(context)?.maybePop(p.selectedAssets);
                }
              : null,
          child: Text(
            selectedCount > 0
                ? '发送(@n)'.trParams({'n': '$selectedCount'})
                : '发送'.tr,
            style: TextStyle(
              color: shouldAllowConfirm
                  ? Colors.white
                  : theme.textTheme.bodySmall?.color,
              fontSize: 15,
              fontWeight: FontWeight.w500,
            ),
          ),
        );
      },
    );
  }

  String _originalLabel(List<AssetEntity> assets) {
    final hasVideo = assets.any((asset) => asset.type == AssetType.video);
    final hasImage = assets.any((asset) => asset.type == AssetType.image);

    if (hasImage && hasVideo) return '原图/原视频'.tr;
    if (hasVideo) return '原视频'.tr;
    return '原图'.tr;
  }
}
