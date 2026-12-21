# Ubuntu 24.04 operations host. Puppet owns these resources on every run.
package { ['chrony', 'auditd', 'prometheus-node-exporter']:
  ensure => installed,
}

file { '/etc/default/prometheus-node-exporter':
  ensure  => file,
  owner   => 'root',
  group   => 'root',
  mode    => '0644',
  content => "ARGS=\"--web.listen-address=127.0.0.1:9100\"\n",
  require => Package['prometheus-node-exporter'],
  notify  => Service['prometheus-node-exporter'],
}

service { 'prometheus-node-exporter':
  ensure  => running,
  enable  => true,
  require => File['/etc/default/prometheus-node-exporter'],
}

service { 'chrony':
  ensure  => running,
  enable  => true,
  require => Package['chrony'],
}

service { 'auditd':
  ensure  => running,
  enable  => true,
  require => Package['auditd'],
}

file { '/etc/systemd/journald.conf.d':
  ensure => directory,
  owner  => 'root',
  group  => 'root',
  mode   => '0755',
}

file { '/etc/systemd/journald.conf.d/ops-retention.conf':
  ensure  => file,
  owner   => 'root',
  group   => 'root',
  mode    => '0644',
  content => "[Journal]\nSystemMaxUse=500M\nMaxRetentionSec=14day\n",
  require => File['/etc/systemd/journald.conf.d'],
  notify  => Exec['restart-journald'],
}

exec { 'restart-journald':
  command     => '/bin/systemctl restart systemd-journald',
  refreshonly => true,
}
