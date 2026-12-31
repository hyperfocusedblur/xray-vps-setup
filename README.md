# xray-vps-setup-minimal
Версия под минимальную VPS на *Alpine Linux*, не требующая Docker.
Отличный вариант для дешевых конфигураций 1 vCPU, <= 512mb RAM
* Использует [установщик](https://github.com/XTLS/Xray-install/blob/f93961e31f713f507a0b7d1fa46714a624b3e081/alpinelinux/README.md) от команды XTLS.
* Для легкой генерации клиентских ссылок предоставлен отдельный скрипт generate-client.sh

## Скрипт
```sh
curl -fsSL https://raw.githubusercontent.com/hyperfocusedblur/xray-vps-setup/refs/heads/alpine/vps-setup-minimal.sh | sh
```
- Установит последний Xray-core. По умолчанию для маскировки страницы используется [Confluence](https://github.com/Jolymmiles/confluence-marzban-home). Можно задать свою страницу для фронта, запустив скрипт так:
```sh
HTML=file.html ./vps-setup-minimal.sh
```
- Настроит ротацию логов через cron
- Установит WARP аутбанд для российских сайтов в Xray напрямую, используя Wireguard (минуя устаревший вариант с inbound proxy)
- При отказе от установки WARP, домены категории RU идут в block, для того, чтобы избежать блокировки сервера цензором (можно убрать блок поправив 40-routing.jsonc)

## FAQ
В данном варианте VLESS слушает на 443 и принимате все запросы, делая запрос на локальный Angie(форк nginx) только для сертификатов. В таком варианте задержка будет меньше, чем в варианте с Caddy/NGINX перед VLESS, где происходит множество лишних запросов. 

> [!NOTE]
> Скрипт настраивает 2 входящих соединения (inbounds): VLESS-Vision + Reality и VLESS-XHTTP + Reality, используя механизм *fallbacks* в Xray-core.
>
> Если сервер видит валидное входящее соединение Reality, оно сразу идет на TCP инбаунд (обычный XTLS-RPRX-Vision), если же вы подключаетесь используя транспорт XHTTP, Xray отбросит соединение через Unix сокет на 2-ой инбаунд (fallback).
>
> В обоих случаях используется механизм маскировки Reality. При такой конфигурации можно чередовать способы подключения или использовать одно как запасное.

## Связь
Issues, PR
