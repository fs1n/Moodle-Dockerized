FROM nginx:1.30.9-trixie

RUN apt-get update && apt-get install -y --no-install-recommends \
        lsb-release apt-transport-https ca-certificates curl wget supervisor cron \
    && rm -rf /var/lib/apt/lists/*

RUN wget -O /etc/apt/trusted.gpg.d/php.gpg https://packages.sury.org/php/apt.gpg
RUN sh -c 'echo "deb https://packages.sury.org/php/ $(lsb_release -sc) main" > /etc/apt/sources.list.d/php.list'
RUN apt-get update && apt-get install -y --no-install-recommends \
        php8.4-common php8.4-fpm php8.4-opcache php8.4-mysql php8.4-curl \
        php8.4-gd php8.4-intl php8.4-mbstring php8.4-xml php8.4-zip \
        php8.4-soap php8.4-xmlrpc \
    && rm -rf /var/lib/apt/lists/*

COPY ./nginx/default.conf /etc/nginx/conf.d/default.conf

RUN curl -fsSL --retry 5 --retry-connrefused --retry-max-time 120 https://download.moodle.org/download.php/direct/stable503/moodle-latest-503.tgz | tar xz -C /usr/share/nginx/html

RUN sed -i \
        -e "s|^//     \$CFG->xsendfile = 'X-Accel-Redirect';.*|\$CFG->xsendfile = 'X-Accel-Redirect';|" \
        -e "s|^//     \$CFG->xsendfilealiases = array(|\$CFG->xsendfilealiases = array('/dataroot/' => \$CFG->dataroot);|" \
        /usr/share/nginx/html/moodle/config-dist.php

RUN chown -R nginx:nginx /usr/share/nginx/html/moodle
RUN chmod -R 0755 /usr/share/nginx/html/moodle
RUN mkdir /usr/share/nginx/html/moodledata
RUN chown -R www-data:www-data /usr/share/nginx/html/moodledata
RUN chmod -R 0755 /usr/share/nginx/html/moodledata
RUN mkdir /usr/share/nginx/html/upload_tmp
RUN chown -R www-data:www-data /usr/share/nginx/html/upload_tmp
RUN chmod -R 0755 /usr/share/nginx/html/upload_tmp

RUN sed -i 's/^listen = .*/listen = 127.0.0.1:9000/' /etc/php/8.4/fpm/pool.d/www.conf
RUN sed -i 's/#gzip  on;/gzip on;/g' /etc/nginx/nginx.conf
RUN sed -i 's/#tcp_nopush     on;/tcp_nopush on;/g' /etc/nginx/nginx.conf

COPY ./php/moodle.ini /etc/php/8.4/fpm/conf.d/moodle.ini
COPY ./php/moodle.ini /etc/php/8.4/cli/conf.d/moodle.ini
COPY ./docker/supervisor/supervisord.conf /etc/supervisord.conf

COPY ./cron/crontab /etc/cron.d/moodle
RUN chmod 0644 /etc/cron.d/moodle

COPY ./docker/entrypoint.sh /entrypoint.sh
RUN chmod +x /entrypoint.sh

ENTRYPOINT ["/entrypoint.sh"]
