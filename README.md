# xray-vps-setup
VLESS со своим доменом. А что еще нужно для счастья?  

В данном варианте VLESS слушает на 443 и принимате все запросы, делая запрос на локальный Angie(форк nginx) только для сертификатов. В таком варианте задержка будет меньше, чем в варианте с Caddy/NGINX перед VLESS, где происходит множество лишних запросов. 

> [!NOTE]
> Скрипт настраивает 2 входящих соединения (inbounds): VLESS-Vision + Reality и VLESS-XHTTP + Reality, используя механизм *fallbacks* в Xray-core.
>
> Если сервер видит валидное входящее соединение Reality, оно сразу идет на TCP инбаунд (обычный XTLS-RPRX-Vision), если же вы подключаетесь используя транспорт XHTTP, Xray отбросит соединение через Unix сокет на 2-ой инбаунд (fallback).
>
> В обоих случаях используется механизм маскировки Reality. При такой конфигурации можно чередовать способы подключения или использовать одно как запасное.
## Скрипт

- Установит Xray/Marzban на ваш выбор. Для маскировки страницы используется [Confluence](https://github.com/Jolymmiles/confluence-marzban-home)
- На ваше усмотрение настроит:
- - UFW, запретив все подключения, кроме SSH, 80 и 443.
- - Создаст пользователя для подключения, запретив вход от рута
- - Добавит этому пользователю ключ для SSH, запретив вход по паролю
- - Настроит WARP для ру-сайтов.  
```bash
tmux
bash <(wget -qO- https://raw.githubusercontent.com/hyperfocusedblur/xray-vps-setup/refs/heads/main/vps-setup.sh)
```


## Добавляем подписку и поддержку Mihomo

```
bash <(wget -qO- https://github.com/legiz-ru/marz-sub/raw/main/marz-sub.sh)
```
После этого сделайте `docker compose -f /opt/xray-vps-setup/compose.yml down && docker compose -f /opt/xray-vps-setup/compose.yml up -d` 


## Ручная установка

Описана [здесь](https://github.com/hyperfocusedblur/xray-vps-setup/blob/main/install_in_docker.md).  

## Связь
Issues, PR
