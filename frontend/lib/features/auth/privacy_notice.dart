import 'package:flutter/material.dart';

/// DRAFT privacy notice. Must be reviewed and approved by the City's Data Protection Officer
/// before any real personal data is collected (RA 10173).
const privacyNoticeText = '''
DRAFT — for review by the Data Protection Officer before public use.

What we collect
• Account details: name, e-mail address, optional mobile number.
• For residents: barangay, employment situation, education, skills, work experience and certifications you choose to add.
• Records of your applications, enrollments and referrals made through this platform.

Why we collect it
• To match you with suitable jobs, training and livelihood programmes.
• To process applications and referrals you request.
• To produce aggregated, non-identifying statistics for employment and livelihood planning.

Who can see it
• Employers only see your profile when you apply to their vacancy, and only if you allow profile sharing.
• Authorised PESO officers and assigned barangay personnel may view records needed to assist you.
• Public maps and reports only show aggregated figures. Your home address and exact location are never shown.

Your rights
Under the Data Privacy Act of 2012 you may access, correct, object to processing of, and request deletion of your personal data, and file a complaint with the National Privacy Commission.

This platform supports, and does not replace, the services of the Public Employment Service Office (PESO).
''';

Future<void> showPrivacyNotice(BuildContext context) => showDialog<void>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Privacy notice'),
        content: const SizedBox(width: 560, child: SingleChildScrollView(child: Text(privacyNoticeText))),
        actions: [TextButton(onPressed: () => Navigator.pop(context), child: const Text('Close'))],
      ),
    );
