import 'dart:typed_data';

import 'package:flutter/material.dart';

import '../utils/constants.dart';

/// صورة السائق، وتحتها حرف اسمه: يظهر حين لا صورة أو لم تصل من الشبكة.
class DriverAvatar extends StatelessWidget {
  final String name;
  final String? url;
  final Uint8List? bytes;
  final double radius;

  const DriverAvatar({super.key, required this.name, this.url, this.bytes, this.radius = 30});

  @override
  Widget build(BuildContext context) {
    ImageProvider? image;
    if (bytes != null) {
      image = MemoryImage(bytes!);
    } else if (url != null) {
      image = NetworkImage(url!);
    }
    return CircleAvatar(
      radius: radius,
      backgroundColor: AppColors.go,
      foregroundColor: AppColors.ink,
      foregroundImage: image,
      onForegroundImageError: image == null ? null : (_, __) {},
      child: Text(name.isEmpty ? '؟' : name.characters.first,
          textScaler: TextScaler.noScaling,
          style: TextStyle(fontSize: radius * 0.8, fontWeight: FontWeight.w700)),
    );
  }
}
