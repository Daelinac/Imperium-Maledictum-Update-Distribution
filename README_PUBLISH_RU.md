# Публикация PF200 pf200-hf11.1-crc32-2026.12.26

1. Загрузите папку `releases` из этого набора в корень репозитория `Daelinac/Imperium-Maledictum-Update-Distribution`.
2. Проверьте путь `releases/pf200-hf11.1-crc32-2026.12.26/manifest.json` — без второго вложенного `releases/`.
3. Сделайте commit и скопируйте полный 40-символьный SHA этого commit.
4. Скопируйте `channels/stable.json.template` в `channels/stable.json`.
5. Замените `REPLACE_WITH_40_CHAR_COMMIT_SHA` на SHA из шага 3 и сохраните файл.
6. Сделайте отдельный commit с `channels/stable.json`.
7. В TTS нажмите `ПРОВЕРИТЬ РЕЛИЗ`. К скачиванию переходите только после успешной проверки manifest.

Manifest v2 содержит точный UTF-8 размер, SHA-256 (контроль публикации) и CRC32 (быстрая проверка целостности внутри TTS). Runtime-файлы не нарезаются и HTTP Range не используется.
