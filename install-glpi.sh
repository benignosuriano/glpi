#!/bin/bash
set -euo pipefail

echo "#########################################################"
echo " Script para Instalacao do GLPI no Ubuntu 22.04 (Nginx)"
echo "#########################################################"

# --------- Variaveis ---------
GLPI_VERSION="10.0.15"
GLPI_TGZ="glpi-${GLPI_VERSION}.tgz"
GLPI_URL="https://github.com/glpi-project/glpi/releases/download/${GLPI_VERSION}/${GLPI_TGZ}"
GLPI_DIR="/var/www/glpi"
DB_NAME="glpi"
DB_USER="glpi"
DB_PASS="1cd73cddc8dad1fef981391f"   # <<-- ALTERE DEPOIS!
TZ="America/Sao_Paulo"

# Detecta versao do PHP instalada (8.1/8.2/8.3...)
PHPV="$(php -r 'echo PHP_MAJOR_VERSION.\".\".PHP_MINOR_VERSION;')"
PHP_FPM_SVC="php${PHPV}-fpm"
PHP_INI="/etc/php/${PHPV}/fpm/php.ini"
PHP_SOCK="/run/php/php${PHPV}-fpm.sock"

echo "[*] PHP detectado: ${PHPV}"

# 1. Atualiza pacotes
apt update

# 2. Instala softwares necessários
apt install -y \
  nginx \
  mariadb-server mariadb-client \
  php-fpm \
  php-curl php-gd php-intl php-mysql php-bz2 php-zip php-exif php-ldap php-opcache php-mbstring php-xml \
  bzip2 unzip wget tar

# 3. Cria banco e usuario do GLPI (MariaDB)
echo "[*] Configurando MariaDB..."
mysql -e "CREATE DATABASE IF NOT EXISTS \`${DB_NAME}\` DEFAULT CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci;"
mysql -e "CREATE USER IF NOT EXISTS '${DB_USER}'@'localhost' IDENTIFIED BY '${DB_PASS}';"
mysql -e "GRANT ALL PRIVILEGES ON \`${DB_NAME}\`.* TO '${DB_USER}'@'localhost';"
# Grant de timezone (necessario para GLPI < 10.0.20)
mysql -e "GRANT SELECT ON mysql.time_zone_name TO '${DB_USER}'@'localhost';"
mysql -e "FLUSH PRIVILEGES;"

# 4. Carrega timezones no MySQL/MariaDB
echo "[*] Carregando timezones no MariaDB..."
mysql_tzinfo_to_sql /usr/share/zoneinfo | mysql -u root mysql || true

# 5. Ajustes no php.ini (httponly e timezone)
echo "[*] Ajustando ${PHP_INI}..."
sed -i "s@^;*session.cookie_httponly *=.*@session.cookie_httponly = On@" "${PHP_INI}"
sed -i "s@^;*date.timezone *=.*@date.timezone = ${TZ}@" "${PHP_INI}"

# 6. Nginx server block (sem sobrescrever nginx.conf)
echo "[*] Criando server block do Nginx..."
cat >/etc/nginx/sites-available/glpi <<EOF
server {
    listen 80;
    server_name _;

    root ${GLPI_DIR};
    index index.php;

    # Segurança básica
    location ~* \.(ini|dist|sh|sql|yml|yaml|md|twig|lock|json|phar|po|mo|map|ts)$ { deny all; }
    location ~* /(config|files|scripts|tests|tools|vendor)/ { deny all; }

    location / {
        try_files \$uri /index.php\$is_args\$args;
    }

    location ~ \.php$ {
        include snippets/fastcgi-php.conf;
        fastcgi_pass unix:${PHP_SOCK};
    }

    client_max_body_size 20m;
}
EOF

# Desabilita default e habilita GLPI
rm -f /etc/nginx/sites-enabled/default
ln -sf /etc/nginx/sites-available/glpi /etc/nginx/sites-enabled/glpi

# 7. Reinicia serviços
echo "[*] Reiniciando serviços..."
systemctl enable --now mariadb
systemctl enable --now nginx
systemctl enable --now "${PHP_FPM_SVC}"
systemctl restart "${PHP_FPM_SVC}" nginx mariadb

# 8. Download do GLPI
echo "[*] Baixando GLPI ${GLPI_VERSION}..."
cd /tmp
wget -q "${GLPI_URL}"
tar -zxf "${GLPI_TGZ}"

# 9. Move GLPI para /var/www/glpi
echo "[*] Instalando em ${GLPI_DIR}..."
rm -rf "${GLPI_DIR}"
mv /tmp/glpi "${GLPI_DIR}"

# 10. Permissoes minimas para instalar
chown -R www-data:www-data "${GLPI_DIR}"

# 11. Tentativa de instalação via CLI (se existir bin/console no pacote)
if [ -x "${GLPI_DIR}/bin/console" ]; then
  echo "[*] Encontrado bin/console. Instalando via CLI..."
  sudo -u www-data php "${GLPI_DIR}/bin/console" db:install \
    --default-language=pt_BR \
    --db-host=localhost \
    --db-port=3306 \
    --db-name="${DB_NAME}" \
    --db-user="${DB_USER}" \
    --db-password="${DB_PASS}" \
    --no-interaction || true
else
  echo "[!] bin/console NAO encontrado no tarball. Pulei a instalacao CLI."
  echo "    Conclua o wizard via navegador: http://SEU_IP/ (ou /glpi)"
fi

# 12. Ajustes de segurança (arquivos / pastas fora do webroot)
echo "[*] Ajustes de segurança e caminhos persistentes..."
mkdir -p /var/lib/glpi /var/log/glpi /etc/glpi
chown -R www-data:www-data /var/lib/glpi /var/log/glpi /etc/glpi

# downstream.php para apontar CONFIG fora do webroot
cat >/var/www/glpi/inc/downstream.php <<'PHP'
<?php
define('GLPI_CONFIG_DIR', '/etc/glpi/');
if (file_exists(GLPI_CONFIG_DIR . '/local_define.php')) {
   require_once GLPI_CONFIG_DIR . '/local_define.php';
}
PHP

# local_define.php com caminhos de VAR/LOG
cat >/etc/glpi/local_define.php <<'PHP'
<?php
define('GLPI_VAR_DIR', '/var/lib/glpi');
define('GLPI_DOC_DIR', GLPI_VAR_DIR);
define('GLPI_CRON_DIR', GLPI_VAR_DIR . '/_cron');
define('GLPI_DUMP_DIR', GLPI_VAR_DIR . '/_dumps');
define('GLPI_GRAPH_DIR', GLPI_VAR_DIR . '/_graphs');
define('GLPI_LOCK_DIR', GLPI_VAR_DIR . '/_lock');
define('GLPI_PICTURE_DIR', GLPI_VAR_DIR . '/_pictures');
define('GLPI_PLUGIN_DOC_DIR', GLPI_VAR_DIR . '/_plugins');
define('GLPI_RSS_DIR', GLPI_VAR_DIR . '/_rss');
define('GLPI_SESSION_DIR', GLPI_VAR_DIR . '/_sessions');
define('GLPI_TMP_DIR', GLPI_VAR_DIR . '/_tmp');
define('GLPI_UPLOAD_DIR', GLPI_VAR_DIR . '/_uploads');
define('GLPI_CACHE_DIR', GLPI_VAR_DIR . '/_cache');
define('GLPI_LOG_DIR', '/var/log/glpi');
PHP

# Permissoes finais (codigo somente leitura; pastas var/config/log com www-data)
find "${GLPI_DIR}" -type f -exec chmod 0644 {} \;
find "${GLPI_DIR}" -type d -exec chmod 0755 {} \;
chown -R root:root "${GLPI_DIR}"
chown -R www-data:www-data /etc/glpi /var/lib/glpi /var/log/glpi
# marketplace precisa ser gravavel
chown -R www-data:www-data "${GLPI_DIR}/marketplace" || true

systemctl restart "${PHP_FPM_SVC}" nginx

echo "#########################################################"
echo " INSTALACAO FINALIZADA."
echo " Acesse: http://SEU_SERVIDOR/ (ou http://SEU_SERVIDOR/glpi)"
echo " Usuario padrao (se instalou via wizard): glpi / glpi"
echo " Lembre-se de ALTERAR a senha do DB no script e remover o grant de timezone quando atualizar para >= 10.0.20."
echo "#########################################################"
