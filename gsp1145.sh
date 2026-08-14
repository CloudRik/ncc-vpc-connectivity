# Colors for console output
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
CYAN='\033[0;36m'
NC='\033[0m'

echo -e "${YELLOW}Starting universal automated script for NCC Lab...${NC}"

# 1. Dynamically detect Project, Instance, Region, and Zone
export PROJECT_ID=$(gcloud config get-value project)
echo -e "${CYAN}==> Detecting resources automatically...${NC}"

export SQL_INSTANCE=$(gcloud sql instances list --format="value(name)" --filter="name ~ cloudsql-postgres" | head -n 1)
export REGION=$(gcloud sql instances describe $SQL_INSTANCE --format="value(region)")
export ZONE=$(gcloud compute instances list --filter="name=cloudsql-client" --format="value(zone.basename())" | head -n 1)

echo -e "${GREEN}Detected Project:  $PROJECT_ID${NC}"
echo -e "${GREEN}Detected Instance: $SQL_INSTANCE${NC}"
echo -e "${GREEN}Detected Region:   $REGION${NC}"
echo -e "${GREEN}Detected Zone:     $ZONE${NC}"

# 2. Enable API
echo -e "${CYAN}==> Enabling Network Connectivity API...${NC}"
gcloud services enable networkconnectivity.googleapis.com

# 3. Task 1: Create Hub
echo -e "${CYAN}==> Task 1: Creating NCC Hub...${NC}"
gcloud network-connectivity hubs create ncc-hub

# 4. Task 2: Configure Spokes
echo -e "${CYAN}==> Task 2: Creating Spoke 1 & Spoke 2...${NC}"
gcloud network-connectivity spokes linked-vpc-network create vpc1-spoke1 \
    --hub=ncc-hub \
    --vpc-network=vpc1-ncc \
    --exclude-export-ranges=10.1.2.0/24 \
    --global

gcloud network-connectivity spokes linked-vpc-network create vpc2-spoke2 \
    --hub=ncc-hub \
    --vpc-network=vpc2-ncc \
    --exclude-export-ranges=10.3.3.0/24 \
    --global

# 5. Task 4: Private Service Connect & Dynamic IP/DNS
echo -e "${CYAN}==> Task 4: Configuring PSC & Cloud DNS...${NC}"
SUBNET_CIDR=$(gcloud compute networks subnets describe vpc2-ncc-subnet1 --region=$REGION --format="value(ipCidrRange)")
IP_PREFIX=$(echo $SUBNET_CIDR | cut -d'.' -f1-3)
RESERVED_IP="${IP_PREFIX}.50"

gcloud compute addresses create cloudsql-psc \
    --project=$PROJECT_ID \
    --region=$REGION \
    --subnet=vpc2-ncc-subnet1 \
    --addresses=$RESERVED_IP

SERVICE_ATTACHMENT=$(gcloud sql instances describe $SQL_INSTANCE \
    --project=$PROJECT_ID \
    --format="value(pscServiceAttachmentLink)")

gcloud compute forwarding-rules create cloudsql-psc-ep \
    --address=cloudsql-psc \
    --project=$PROJECT_ID \
    --region=$REGION \
    --network=vpc2-ncc \
    --target-service-attachment=$SERVICE_ATTACHMENT \
    --allow-psc-global-access

gcloud dns managed-zones create cloudsql-dns \
    --project=$PROJECT_ID \
    --description="DNS zone for the Cloud SQL instances" \
    --dns-name="${REGION}.sql.goog." \
    --networks=vpc2-ncc \
    --visibility=private

DNS_RECORD=$(gcloud sql instances describe $SQL_INSTANCE \
    --project=$PROJECT_ID \
    --format="value(dnsName)")

gcloud dns record-sets create $DNS_RECORD \
    --project=$PROJECT_ID \
    --type=A \
    --rrdatas=$RESERVED_IP \
    --zone=cloudsql-dns

# 6. Task 5: Database Setup on Client VM
echo -e "${CYAN}==> Task 5: Creating database records inside VM...${NC}"
gcloud compute ssh "cloudsql-client" \
    --zone=$ZONE \
    --tunnel-through-iap \
    --project=$PROJECT_ID \
    --quiet \
    --command="PGPASSWORD=changeme psql \"sslmode=disable dbname=postgres user=postgres host=$DNS_RECORD\" -c \"CREATE DATABASE company;\" && PGPASSWORD=changeme psql \"sslmode=disable dbname=company user=postgres host=$DNS_RECORD\" -c \"CREATE TABLE employees (id SERIAL PRIMARY KEY, first VARCHAR(255) NOT NULL, last VARCHAR(255) NOT NULL, salary DECIMAL(10, 2)); INSERT INTO employees (first, last, salary) VALUES ('Max', 'Mustermann', 5000.00), ('Anna', 'Schmidt', 7000.00), ('Peter', 'Mayer', 6000.00);\""

echo -e "${GREEN}====================================================${NC}"
echo -e "${GREEN}   LAB COMPLETED SUCCESSFULLY! CHECK YOUR SCORE!    ${NC}"
echo -e "${GREEN}====================================================${NC}"
