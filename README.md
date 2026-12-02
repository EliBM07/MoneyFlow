# MoneyFlow

Aplicación móvil Flutter para registrar gastos personales, categorías y presupuestos. Usa SQLite para datos locales, Firebase Authentication para cuentas y Cloud Firestore para sincronizar las tres entidades.

## Requisitos

- Flutter compatible con el SDK declarado en `pubspec.yaml` (Dart `^3.13.4`).
- Android Studio y Android SDK.
- Proyecto Firebase con Authentication por correo/contraseña y Cloud Firestore habilitados.

## Instalación

1. Clona el repositorio y entra a la carpeta del proyecto.
2. Ejecuta `flutter pub get`.
3. Configura Firebase para Android con el application ID definido en `android/app/build.gradle.kts`. Coloca tu propio `google-services.json` en `android/app/` y genera `lib/firebase_options.dart` con FlutterFire CLI. Ambos archivos son locales y están excluidos del repositorio para no publicar la configuración de otro proyecto.
4. En Firebase Console habilita Email/Password en Authentication y crea la base Firestore.
5. Publica las reglas con `firebase deploy --only firestore:rules` (o copia `firestore.rules` desde Firebase Console).
6. Ejecuta `flutter run`.

No uses las credenciales de ejemplo como configuración de producción. Restringe las API keys por aplicación en Google Cloud y activa App Check antes de distribuir la app.

## Funcionalidad comprobada en el código

- Registro, inicio y cierre de sesión con Firebase Authentication.
- CRUD local de gastos, categorías y presupuestos mediante SQLite.
- Pantalla CRUD de categorías con protección que impide eliminar una categoría asociada a gastos o presupuestos.
- Datos con `owner_uid` para consultas de gastos/categorías/presupuestos y `sync_id` UUID para entidades.
- Sincronización Firestore de categorías, gastos y presupuestos bajo `users/{uid}/.../{sync_id}`, respetando orden de categoría antes de entidades relacionadas.
- Eliminaciones remotas como tombstones para que otros dispositivos puedan aplicar bajas; los conflictos de borrado contra cambios/referencias locales se conservan en `sync_conflicts`.
- Cola local `sync_outbox`; los cambios de gastos, categorías y presupuestos y su operación pendiente se guardan en una transacción SQLite.
- Captura/selección de comprobantes desde cámara o galería; las imágenes nuevas quedan serializadas en la base SQLite cifrada y no se envían a Firestore.
- Notificación local programada al alcanzar 80 % o superar un presupuesto.
- Formatos de moneda/fecha con `intl`; selección de imágenes con `image_picker`.

## Límites conocidos

- La sincronización Firestore está implementada en las tres entidades, pero todavía no se ha validado en dos dispositivos reales. Los gastos heredados que solo llevan IDs locales de categoría no se pueden relacionar con seguridad en otro dispositivo; esos documentos se dejan sin importar.
- Las operaciones con UID verificable se copian a `sync_outbox`. Los pendientes antiguos con UID vacío quedan en cuarentena y la tabla antigua permanece como archivo histórico para no borrar evidencia.
- SQLite usa SQLCipher con una clave aleatoria guardada en almacenamiento seguro del dispositivo. La migración desde SQLite claro conserva una copia temporal, exporta con `sqlcipher_export`, comprueba integridad/conteos y solo después sustituye el archivo. En el esquema 9, la cola anterior queda archivada y los pendientes con UID verificable se copian a `sync_outbox`; la migración 10 agrega `sync_conflicts`. La prueba de migración v5 y recibos históricos pasó en el emulador Android.
- Las rutas de comprobantes existentes dentro del directorio privado de documentos se convierten a datos embebidos en SQLite cifrado; el archivo claro se elimina tras verificar la base cifrada. Las rutas externas o inexistentes se conservan para evitar perder referencias.
- No hay cobertura validada en dos dispositivos ni de bases reales de todas las versiones. La integración Firebase requiere configuración propia y reglas desplegadas.
- Las pruebas de AuthGate/Firestore con Firebase simulado y de sincronización contra un emulador de Firestore todavía están pendientes.

## Comprobaciones

```powershell
flutter analyze
flutter test
```

El conjunto unitario actual prueba UUID aleatorios, convergencia de identidades predeterminadas, serialización de modelos, snapshots Firestore con fechas y configuración raíz de Material 3. `flutter analyze --no-pub` y `flutter test --no-pub` pasan. Las migraciones SQLCipher v5, recibos históricos y aislamiento de `sync_outbox` pasaron en el emulador; también compila el APK release. Falta cobertura de AuthGate/Firestore con dobles y sincronización entre dos dispositivos.

## Seguridad y datos

Las reglas en `firestore.rules` restringen cada árbol `/users/{uid}/...` a ese UID autenticado. SQLCipher cifra la base local; la clave aleatoria se conserva con `flutter_secure_storage`. Las consultas locales deben recibir el UID de la sesión y nunca se deben reasignar registros históricos sin propietario. Antes de cambiar el proyecto Firebase, conserva una copia de seguridad del proyecto y de `moneyflow.db`.

Reporte técnico: [`docs/reporte_tecnico_moneyflow.pdf`](docs/reporte_tecnico_moneyflow.pdf).
