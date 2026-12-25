class Formatters {
  static String formatBytes(int bytes) {
    if (bytes < 1024) return '$bytes B';
    final kb = bytes / 1024;
    if (kb < 1024) return '${kb.toStringAsFixed(1)} KB';
    final mb = kb / 1024;
    if (mb < 1024) return '${mb.toStringAsFixed(2)} MB';
    final gb = mb / 1024;
    if (gb < 1024) return '${gb.toStringAsFixed(2)} GB';
    final tb = gb / 1024;
    return '${tb.toStringAsFixed(2)} TB';
  }

  static String formatGb(double gb) {
    if (gb < 1.0) {
      final mb = gb * 1024;
      if (mb > 0 && mb < 100) {
        return '${mb.toStringAsFixed(1)} MB';
      }
      return '${mb.toStringAsFixed(0)} MB';
    }
    return '${gb.toStringAsFixed(gb >= 100 ? 1 : 2)} GB';
  }

  static String formatSpeedMbps(double mbps) {
    if (mbps < 1.0) {
      return '${(mbps * 1000).toStringAsFixed(0)} Kbps';
    }
    return '${mbps.toStringAsFixed(1)} Mbps';
  }

  static String formatUptime(Duration duration, {bool arabic = true}) {
    final days = duration.inDays;
    final hours = duration.inHours.remainder(24);
    final minutes = duration.inMinutes.remainder(60);
    if (arabic) {
      if (days > 0) return '$days يوم $hours س $minutes د';
      if (hours > 0) return '$hours ساعة $minutes دقيقة';
      return '$minutes دقيقة';
    } else {
      if (days > 0) return '${days}d ${hours}h ${minutes}m';
      if (hours > 0) return '${hours}h ${minutes}m';
      return '${minutes}m';
    }
  }

  static int passwordStrengthScore(String password) {
    if (password.isEmpty) return 0;
    int score = 0;
    if (password.length >= 8) score += 25;
    if (password.length >= 12) score += 20;
    if (RegExp(r'[A-Z]').hasMatch(password)) score += 15;
    if (RegExp(r'[a-z]').hasMatch(password)) score += 10;
    if (RegExp(r'[0-9]').hasMatch(password)) score += 15;
    if (RegExp(r'[!@#\$%^&*(),.?":{}|<>_\-]').hasMatch(password)) score += 15;
    return score.clamp(0, 100);
  }

  static String normalizeMac(String mac) {
    return mac.trim().toUpperCase().replaceAll('-', ':');
  }
}
