#!/command/with-contenv bash

#####
# Email relay: msmtp is /usr/sbin/sendmail and relays everything, without
# authentication or TLS, to the cluster's mail relay.
#####
MAIL_HOST=${MAIL_HOST:-outbound.kube-mail}
MAIL_PORT=${MAIL_PORT:-25}
MAIL_ROOT=${MAIL_ROOT:-devops@nhsx.uk}

cat > /nhsla/etc/msmtprc <<EOF
# Written by /etc/cont-init.d/02-setup.sh from MAIL_HOST, MAIL_PORT and MAIL_ROOT
defaults
syslog off
aliases /nhsla/etc/msmtp-aliases

account default
host $MAIL_HOST
port $MAIL_PORT
auth off
tls off
# The envelope sender is -f or the message's From: header (/usr/sbin/sendmail
# is a wrapper, /usr/local/sbin/sendmail). This is only used when there's neither.
from $MAIL_ROOT
allow_from_override on
set_from_header auto
EOF

# Mail to a bare local name (root, nhsla, www-data…) goes to MAIL_ROOT
echo "default: $MAIL_ROOT" > /nhsla/etc/msmtp-aliases
#####

#####
# Redis sessions
#####
if [ -n "$REDIS_SESSIONS" ]; then
    if [ -z "$REDIS_HOST" ]; then
      export REDIS_HOST="redis:6379"
    fi
    # If the redis host doesn't have a port then append
    # the default of 6379 for PHP's Redis use.
    if [ -n "$REDIS_HOST" ]; then
      if [[ "$REDIS_HOST" != *":"* ]]; then
        REDIS_HOST="${REDIS_HOST}:6379"
      fi
    fi
    sed -i -e "s|session.save_handler = files|session.save_handler = redis|g" /nhsla/etc/php.ini
    sed -i -e "s|session.save_path = \"/tmp\"|session.save_path = \"tcp://$REDIS_HOST\"|g" /nhsla/etc/php.ini
fi

####

#####
# Force PHP errors in Staging and Production
#####
if [ "$ENVIRONMENT" != "production" ]; then
  sed -i "s|display_errors = Off|display_errors = On|" /nhsla/etc/php.ini
fi
#####
