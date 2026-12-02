# Open in Cadence / Открыть в Cadence

**English.** Install and launch Cadence.app 0.4.1 or later. In Chrome, Arc or Brave, open the extensions manager (e.g. `chrome://extensions` in Chrome), enable **Developer mode**, choose **Load unpacked** and select this directory, the one containing `manifest.json`. Keep the directory in place. Other Chromium browsers that support unpacked Manifest V3 extensions use the same mechanism (Edge, Dia, Vivaldi); prompts and policies vary.

When a top-level Apple Music or Apple Podcasts HTTPS page opens, the extension asks to open its URL in Cadence at document start. The browser may ask for confirmation or require you to click **Open in Cadence**. To keep the web page, choose **Stay in browser**: it adds `cadence_web=1` to that URL. The extension cannot intercept the initial network request or override browser policy. It requests no background, storage or other-site permissions and sends nothing to a server. Remove or disable it in the extensions manager.

**Safari:** this unpacked Chromium extension cannot be loaded in Safari. Use Cadence’s **Open Link…** (`⌘L`) for HTTPS links, or enable system scheme handling in Cadence settings for links such as `music://` and `podcasts://`.

**По-русски.** Установите и запустите Cadence.app версии 0.4.1 или новее. В Chrome, Arc или Brave откройте страницу расширений (например, `chrome://extensions` в Chrome), включите **Режим разработчика**, нажмите **Загрузить распакованное расширение** и выберите эту папку с файлом `manifest.json`. Не перемещайте её после установки. Другие браузеры на Chromium с поддержкой распакованных расширений Manifest V3 используют тот же механизм (Edge, Dia, Vivaldi); системные запросы и ограничения могут отличаться.

При открытии HTTPS-страницы Apple Music или Apple Podcasts в основной вкладке расширение предлагает передать адрес в Cadence в начале загрузки документа. Браузер может запросить подтверждение или потребовать нажатия **Открыть в Cadence**. Чтобы остаться на сайте, нажмите **Открыть в браузере**: к адресу добавится `cadence_web=1`. Расширение не перехватывает первый сетевой запрос, не обходит ограничения браузера, не работает в фоне, не использует хранилище и не отправляет данные на сервер. Удалить или выключить его можно на странице расширений.

**Safari:** распакованное расширение Chromium установить нельзя. Вставьте HTTPS-ссылку в Cadence через **Открыть ссылку…** (`⌘L`), а для ссылок `music://` и `podcasts://` включите системный обработчик в настройках Cadence.
