import 'package:flutter/material.dart';

import 'package:an_agency/core/ui/app_theme.dart';

/// Says that the figures on screen are the ones this device saved last time. [failed]: the newest
/// couldn't be read, so these stay.
class SavedNote extends StatelessWidget {
  final bool failed;
  const SavedNote({super.key, this.failed = false});

  @override
  Widget build(BuildContext context) => Container(
        margin: const EdgeInsets.only(bottom: 10),
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
        decoration: BoxDecoration(color: AppColors.blueBg, borderRadius: BorderRadius.circular(10)),
        child: Row(children: [
          // Nothing that moves: redrawing a long page for it held up the newest figures themselves.
          Icon(failed ? Icons.cloud_off : Icons.sync, size: 16, color: AppColors.navy),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              failed ? "Couldn't get the newest figures. These were saved earlier." : 'Saved figures. Getting the newest…',
              style: const TextStyle(fontSize: 12.5, color: AppColors.navy, fontWeight: FontWeight.w600),
            ),
          ),
        ]),
      );
}
