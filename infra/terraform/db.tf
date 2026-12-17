data "aws_ami" "ubuntu" {
  most_recent = true
  owners      = ["099720109477"]
  filter {
    name   = "name"
    values = ["ubuntu/images/hvm-ssd-gp3/ubuntu-noble-24.04-amd64-server-*"]
  }
}

# --- IAM role for DB VMs: SSM login, read secret, write backups ---
resource "aws_iam_role" "db" {
  name = "${var.prefix}-db-role"
  assume_role_policy = jsonencode({
    Version   = "2012-10-17"
    Statement = [{ Effect = "Allow", Principal = { Service = "ec2.amazonaws.com" }, Action = "sts:AssumeRole" }]
  })
}

resource "aws_iam_role_policy_attachment" "db_ssm" {
  role       = aws_iam_role.db.name
  policy_arn = "arn:aws:iam::aws:policy/AmazonSSMManagedInstanceCore"
}

resource "aws_iam_role_policy" "db" {
  name = "${var.prefix}-db-access"
  role = aws_iam_role.db.id
  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      { Effect = "Allow", Action = ["secretsmanager:GetSecretValue"], Resource = aws_secretsmanager_secret.db.arn },
      { Effect = "Allow", Action = ["s3:PutObject", "s3:GetObject", "s3:ListBucket"], Resource = [aws_s3_bucket.data.arn, "${aws_s3_bucket.data.arn}/*"] }
    ]
  })
}

resource "aws_iam_instance_profile" "db" {
  name = "${var.prefix}-db-profile"
  role = aws_iam_role.db.name
}

resource "aws_security_group" "clickhouse" {
  name   = "${var.prefix}-sg-clickhouse"
  vpc_id = aws_vpc.main.id
  ingress {
    description = "ClickHouse HTTP and native from app subnets"
    from_port   = 8123
    to_port     = 9000
    protocol    = "tcp"
    cidr_blocks = var.app_subnets
  }
  egress {
    from_port   = 0
    to_port     = 0
    protocol    = "-1"
    cidr_blocks = ["0.0.0.0/0"]
  }
  tags = { Name = "${var.prefix}-sg-clickhouse" }
}

# --- PostgreSQL primary (AZ a) ---
resource "aws_instance" "pg_primary" {
  ami                    = data.aws_ami.ubuntu.id
  instance_type          = "t3.micro"
  subnet_id              = aws_subnet.db[0].id
  vpc_security_group_ids = [aws_security_group.db.id]
  iam_instance_profile   = aws_iam_instance_profile.db.name
  depends_on             = [aws_nat_gateway.nat, aws_route_table_association.db]
  tags                   = { Name = "${var.prefix}-pg-primary", Role = "primary" }
  user_data              = <<-EOT
    #!/bin/bash
    set -e
    apt-get update
    DEBIAN_FRONTEND=noninteractive apt-get install -y postgresql postgresql-contrib
    snap install aws-cli --classic
    PW=$(/snap/bin/aws secretsmanager get-secret-value --region ${var.region} --secret-id ${aws_secretsmanager_secret.db.name} --query SecretString --output text)
    PGV=$(ls /etc/postgresql)
    CONF=/etc/postgresql/$PGV/main
    echo "listen_addresses = '*'" >> $CONF/postgresql.conf
    echo "wal_level = replica" >> $CONF/postgresql.conf
    echo "host all all ${var.vpc_cidr} scram-sha-256" >> $CONF/pg_hba.conf
    echo "host replication replicator ${var.vpc_cidr} scram-sha-256" >> $CONF/pg_hba.conf
    systemctl restart postgresql
    sudo -u postgres psql -c "CREATE ROLE replicator WITH REPLICATION LOGIN PASSWORD '$PW';"
    sudo -u postgres psql -c "CREATE ROLE app LOGIN PASSWORD '$PW';"
    sudo -u postgres psql -c "CREATE DATABASE labbooking OWNER app;"
    cat > /usr/local/bin/pg-backup.sh <<'B'
    #!/bin/bash
    TS=$(date +%Y%m%d-%H%M)
    sudo -u postgres pg_dump labbooking | gzip | /snap/bin/aws s3 cp - s3://${aws_s3_bucket.data.bucket}/backups/labbooking-$TS.sql.gz
    B
    chmod +x /usr/local/bin/pg-backup.sh
    echo "0 * * * * root /usr/local/bin/pg-backup.sh" > /etc/cron.d/pg-backup
    /usr/local/bin/pg-backup.sh
  EOT
}

# --- PostgreSQL replica (AZ b) ---
resource "aws_instance" "pg_replica" {
  ami                    = data.aws_ami.ubuntu.id
  instance_type          = "t3.micro"
  subnet_id              = aws_subnet.db[1].id
  vpc_security_group_ids = [aws_security_group.db.id]
  iam_instance_profile   = aws_iam_instance_profile.db.name
  tags                   = { Name = "${var.prefix}-pg-replica", Role = "replica" }
  user_data              = <<-EOT
    #!/bin/bash
    set -e
    apt-get update
    DEBIAN_FRONTEND=noninteractive apt-get install -y postgresql postgresql-contrib
    snap install aws-cli --classic
    PW=$(/snap/bin/aws secretsmanager get-secret-value --region ${var.region} --secret-id ${aws_secretsmanager_secret.db.name} --query SecretString --output text)
    PGV=$(ls /etc/postgresql)
    CONF=/etc/postgresql/$PGV/main
    DATA=/var/lib/postgresql/$PGV/main
    systemctl stop postgresql
    rm -rf $DATA
    until sudo -u postgres env PGPASSWORD=$PW pg_basebackup -h ${aws_instance.pg_primary.private_ip} -U replicator -D $DATA -R -X stream; do
      sleep 15; rm -rf $DATA
    done
    echo "listen_addresses = '*'" >> $CONF/postgresql.conf
    echo "host all all ${var.vpc_cidr} scram-sha-256" >> $CONF/pg_hba.conf
    systemctl start postgresql
  EOT
}

# --- ClickHouse (AZ a) ---
resource "aws_instance" "clickhouse" {
  ami                    = data.aws_ami.ubuntu.id
  instance_type          = "t3.small"
  subnet_id              = aws_subnet.db[0].id
  vpc_security_group_ids = [aws_security_group.clickhouse.id]
  iam_instance_profile   = aws_iam_instance_profile.db.name
  depends_on             = [aws_nat_gateway.nat, aws_route_table_association.db]
  tags                   = { Name = "${var.prefix}-clickhouse" }
  user_data              = <<-EOT
    #!/bin/bash
    set -e
    apt-get update
    apt-get install -y ca-certificates curl gnupg
    curl -fsSL https://packages.clickhouse.com/rpm/lts/repodata/repomd.xml.key | gpg --dearmor -o /usr/share/keyrings/clickhouse-keyring.gpg
    echo "deb [signed-by=/usr/share/keyrings/clickhouse-keyring.gpg] https://packages.clickhouse.com/deb stable main" > /etc/apt/sources.list.d/clickhouse.list
    apt-get update
    DEBIAN_FRONTEND=noninteractive apt-get install -y clickhouse-server clickhouse-client
    echo "<clickhouse><listen_host>0.0.0.0</listen_host></clickhouse>" > /etc/clickhouse-server/config.d/listen.xml
    systemctl enable --now clickhouse-server
  EOT
}

output "pg_primary_ip" { value = aws_instance.pg_primary.private_ip }
output "pg_replica_ip" { value = aws_instance.pg_replica.private_ip }
output "clickhouse_ip" { value = aws_instance.clickhouse.private_ip }
