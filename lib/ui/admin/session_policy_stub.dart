import 'package:flutter/foundation.dart';

import 'session_policy.dart' show RememberMeStorage;

VoidCallback addWindowFocusListener(VoidCallback onFocus) => () {};

String? _noRead(String _) => null;
void _noWrite(String _, String _) {}
void _noRemove(String _) {}

RememberMeStorage getRememberMeStorage() => const RememberMeStorage(
      readLocal: _noRead,
      writeLocal: _noWrite,
      removeLocal: _noRemove,
      readSession: _noRead,
      writeSession: _noWrite,
      removeSession: _noRemove,
    );
