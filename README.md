# Lightroom Project (Android)

مشروع أندرويد مبني من الصفر باستخدام **كود مصدر جافا (Java)** و **Gradle**، مع موارد من المشروع الأصلي (صور، أصول، تخطيطات).

## ما يحتويه المشروع
- واجهة رئيسية لعرض الصور في شبكة (Grid)
- زر لاختيار صورة من المعرض
- دعم SQLite/ملفات للأصول
- جميع المكتبات تُحمل تلقائياً عبر Gradle من الإنترنت (لا شيء مدمج مسبقاً)

## بنية المشروع
```
app/
├── build.gradle
├── src/main/
│   ├── AndroidManifest.xml
│   ├── java/com/example/lightroom/MainActivity.java
│   ├── res/
│   │   ├── layout/
│   │   ├── drawable/
│   │   ├── values/
│   │   └── mipmap-*/
│   └── assets/
```

## بناء المشروع
1. ثبت **Android Studio** أو **Android SDK** مع **JDK 11+**.
2. افتح المجلد `lightroom-project` في Android Studio.
3. اترك Gradle ينزّل جميع المكتبات تلقائياً (الإنترنت مطلوب).
4. اضغط Run لتشغيل التطبيق على محاكي أو جهاز حقيقي.

## أذونات مطلوبة
- `INTERNET`
- `READ_EXTERNAL_STORAGE`
- `WRITE_EXTERNAL_STORAGE` (حتى أندرويد 9)

## الرفع على جيت هاب
```bash
git init
git add .
git commit -m "Initial commit: Lightroom Android project"
git branch -M main
git remote add origin https://github.com/YOUR_USERNAME/lightroom-project.git
git push -u origin main
```

## ملاحظة هامة
هذا المشروع تم إعادة بناؤه من الصفر باستخدام موارد المشروع الأصلي. ملفات `.dex` و `.so` الأصلية غير مضمنة لأنها بايت كود مجمّع لا يمكن بناؤه مباشرة عبر Gradle.
