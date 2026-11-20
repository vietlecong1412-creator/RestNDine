import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:provider/provider.dart';
import 'config/app_theme.dart';
import 'providers/auth_provider.dart';
import 'providers/location_provider.dart';
import 'providers/place_provider.dart';
import 'providers/route_provider.dart';
import 'screens/place_detail/place_detail_screen.dart';
import 'screens/shell/main_shell.dart';
import 'utils/deep_link.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  // Font đóng gói kèm app (OFL) cần hiện trong mục "Giấy phép" của hộp thoại Giới thiệu
  LicenseRegistry.addLicense(() async* {
    final license = await rootBundle.loadString('assets/fonts/OFL.txt');
    yield LicenseEntryWithLineBreaks(const ['Plus Jakarta Sans'], license);
  });
  runApp(const RestNDineApp());
}

class RestNDineApp extends StatelessWidget {
  const RestNDineApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MultiProvider(
      providers: [
        ChangeNotifierProvider(create: (_) => AuthProvider()),
        // Hỏi quyền/lấy vị trí khi khởi động: MainShell gọi LocationProvider.startup()
        ChangeNotifierProvider(create: (_) => LocationProvider()),
        ChangeNotifierProvider(create: (context) {
          // Có vị trí thì danh sách xếp quán gần nhất lên đầu (sống cùng app nên không cần gỡ listener)
          final location = context.read<LocationProvider>();
          final places = PlaceProvider();
          location.addListener(() => places.setUserLocation(location.position));
          // Đăng nhập / đăng xuất thì tải lại / xoá danh sách "Đã lưu"
          final auth = context.read<AuthProvider>();
          String? savedFor;
          void syncSaved() {
            if (auth.isRestoring) return;
            final uid = auth.user?.id;
            if (uid == savedFor) return;
            savedFor = uid;
            places.loadSaved(signedIn: uid != null);
          }
          auth.addListener(syncSaved);
          syncSaved();
          return places;
        }),
        ChangeNotifierProvider(create: (_) => ShellController()),
        // Chỉ đường ngay trong app (vẽ tuyến trên tab Bản đồ)
        ChangeNotifierProvider(create: (_) => RouteProvider()),
      ],
      child: MaterialApp(
        title: 'RestNDine',
        debugShowCheckedModeBanner: false,
        theme: AppTheme.light,
        darkTheme: AppTheme.dark,
        themeMode: ThemeMode.system,
        // Chuỗi hệ thống (menu Sao chép/Dán, tooltip, hộp thoại) bằng tiếng Việt
        locale: const Locale('vi'),
        supportedLocales: const [Locale('vi'), Locale('en')],
        localizationsDelegates: GlobalMaterialLocalizations.delegates,
        // Vẫn tôn trọng cỡ chữ hệ thống nhưng chặn mức quá lớn làm vỡ bố cục
        builder: (context, child) {
          final media = MediaQuery.of(context);
          return MediaQuery(
            data: media.copyWith(
              textScaler: media.textScaler.clamp(minScaleFactor: 0.9, maxScaleFactor: 1.3),
            ),
            child: child!,
          );
        },
        // Link chia sẻ "<máy chủ>/?place=12" hoặc "/Place/Details/12" mở thẳng trang chi tiết.
        // Lúc khởi động chỉ dựng MainShell rồi MainShell tự push trang chi tiết: dựng sẵn cả hai
        // route thì Android không biết còn trang để quay lại, bấm Back là thoát app.
        onGenerateInitialRoutes: (name) {
          pendingLaunchPlaceId = placeIdFromLink(name);
          return [MaterialPageRoute(builder: (_) => const MainShell())];
        },
        // App đang mở mà nhận link: Flutter push route theo tên
        onGenerateRoute: (settings) {
          if (settings.name == '/') return MaterialPageRoute(settings: settings, builder: (_) => const MainShell());
          final id = placeIdFromLink(settings.name);
          if (id == null) return null;
          return MaterialPageRoute(settings: settings, builder: (_) => PlaceDetailScreen(placeId: id));
        },
        onUnknownRoute: (_) => MaterialPageRoute(builder: (_) => const MainShell()),
      ),
    );
  }
}
