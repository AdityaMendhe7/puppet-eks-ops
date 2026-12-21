file { '/etc/systemd/system/node-exporter-proxy.socket':
  ensure  => file,
  owner   => 'root',
  group   => 'root',
  mode    => '0644',
  content => "[Unit]\nDescription=Private node exporter proxy socket\n[Socket]\nListenStream=19100\n[Install]\nWantedBy=sockets.target\n",
}

file { '/etc/systemd/system/node-exporter-proxy.service':
  ensure  => file,
  owner   => 'root',
  group   => 'root',
  mode    => '0644',
  content => "[Unit]\nDescription=Proxy to local node exporter\nRequires=node-exporter-proxy.socket\n[Service]\nExecStart=/lib/systemd/systemd-socket-proxyd 127.0.0.1:9100\nDynamicUser=yes\nNoNewPrivileges=yes\nPrivateTmp=yes\nProtectSystem=strict\n",
}

exec { 'reload-node-exporter-proxy-units':
  command     => '/bin/systemctl daemon-reload',
  refreshonly => true,
  subscribe   => [File['/etc/systemd/system/node-exporter-proxy.socket'], File['/etc/systemd/system/node-exporter-proxy.service']],
  notify      => Service['node-exporter-proxy.socket'],
}

service { 'node-exporter-proxy.socket':
  ensure  => running,
  enable  => true,
  require => Exec['reload-node-exporter-proxy-units'],
}
