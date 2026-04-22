#!/usr/bin/env python3
"""Generate clean draw.io diagrams with AWS icons and proper layout."""

import xml.etree.ElementTree as ET
from xml.dom import minidom

# ── Style helpers ──────────────────────────────────────────────────────────────

BASE = ('outlineConnect=0;fontColor=#232F3E;gradientColor=none;strokeColor=none;'
        'dashed=0;verticalLabelPosition=bottom;verticalAlign=top;align=center;html=1;')

def aws(icon, color):
    return f'{BASE}fillColor={color};shape=mxgraph.aws4.resourceIcon;resIcon=mxgraph.aws4.{icon};'

def aws_group(grIcon, stroke, fc='#AAB7B8'):
    return (f'points=[[0,0],[0.25,0],[0.5,0],[0.75,0],[1,0],[1,0.25],[1,0.5],[1,0.75],'
            f'[1,1],[0.75,1],[0.5,1],[0.25,1],[0,1],[0,0.75],[0,0.5],[0,0.25]];'
            f'shape=mxgraph.aws4.group;grIcon=mxgraph.aws4.{grIcon};'
            f'strokeColor={stroke};fillColor=none;verticalAlign=top;align=center;'
            f'spacingTop=25;fontColor={fc};dashed=0;html=1;')

# k8s: colored rounded rects with label INSIDE (avoid white-on-white outside box)
def kube(fill, fc='#ffffff'):
    return (f'rounded=1;whiteSpace=wrap;html=1;fillColor={fill};fontColor={fc};'
            f'strokeColor={fill};align=center;verticalAlign=middle;fontSize=10;')

K_POD  = kube('#326CE5')
K_SVC  = kube('#5B9BD5')
K_ING  = kube('#00857A')
K_STS  = kube('#7B5EA7')
K_CM   = kube('#F0AB00', '#333333')
K_PVC  = kube('#38812F')
K_DEP  = kube('#326CE5')

SECTION = ('swimlane;startSize=28;fillColor=#f8f8f8;fontColor=#333333;'
           'strokeColor=#cccccc;rounded=1;arcSize=2;fontSize=12;fontStyle=1;')

# Edge styles
def orth(ex=0.5, ey=1, nx=0.5, ny=0, dashed=False):
    d = 'dashed=1;' if dashed else ''
    return (f'edgeStyle=orthogonalEdgeStyle;rounded=0;orthogonalLoop=1;html=1;{d}'
            f'exitX={ex};exitY={ey};exitDx=0;exitDy=0;'
            f'entryX={nx};entryY={ny};entryDx=0;entryDy=0;')

R = orth(1, 0.5, 0, 0.5)   # right→left
D = orth(0.5, 1, 0.5, 0)   # down→up
DASHED = orth(1, 0.5, 0, 0.5, True)

# ── XML builder ───────────────────────────────────────────────────────────────

def build_xml(name, cells, pw=1654, ph=1169):
    root = ET.Element('mxfile')
    d = ET.SubElement(root, 'diagram', name=name)
    gm = ET.SubElement(d, 'mxGraphModel',
        dx='1422', dy='762', grid='1', gridSize='10',
        pageWidth=str(pw), pageHeight=str(ph), math='0', shadow='0')
    gr = ET.SubElement(gm, 'root')
    ET.SubElement(gr, 'mxCell', id='0')
    ET.SubElement(gr, 'mxCell', id='1', parent='0')
    for c in cells:
        if c['t'] == 'v':
            el = ET.SubElement(gr, 'mxCell', id=c['id'], value=c['lbl'],
                style=c['sty'], vertex='1', parent=c.get('p', '1'))
            ET.SubElement(el, 'mxGeometry', x=str(c['x']), y=str(c['y']),
                width=str(c['w']), height=str(c['h']), **{'as': 'geometry'})
        else:
            el = ET.SubElement(gr, 'mxCell', id=c['id'], value=c.get('lbl', ''),
                style=c['sty'], edge='1', source=c['src'], target=c['tgt'],
                parent=c.get('p', '1'))
            ET.SubElement(el, 'mxGeometry', relative='1', **{'as': 'geometry'})
    return minidom.parseString(ET.tostring(root, 'unicode')).toprettyxml(indent='  ')

def V(id, lbl, x, y, w, h, sty, p='1'):
    return dict(t='v', id=id, lbl=lbl, x=x, y=y, w=w, h=h, sty=sty, p=p)

def E(id, src, tgt, lbl='', sty=R, p='1'):
    return dict(t='e', id=id, src=src, tgt=tgt, lbl=lbl, sty=sty, p=p)


# ══════════════════════════════════════════════════════════════════════════════
# DIAGRAM 1 — AWS Infrastructure
# ══════════════════════════════════════════════════════════════════════════════
#
# Layout (left→right, top→bottom):
#
#  Col-A (x≈300): Internet→IGW→ElasticIP→EC2→EBS  (inside VPC)
#  Col-B (x≈740): Services: ECR, S3×2, SSM
#  Col-C (x≈920): Services: Secrets, KMS, IAM
#  Col-D (x≈1120): GitHub Actions
#
#  Bottom: Automation (3 clean horizontal rows)
#    Row1: CloudWatch → SNS(inactivity) → Lambda auto_off
#    Row2: EventBridge ───────────────────↗ (enters auto_off bottom)
#    Row3: Budgets → SNS(alerts) → Lambda auto_destroy
#    Row4: Lambda auto_on (manual)
#    Right: EC2 reference (all lambdas connect right→left into it)

def diagram1():
    C = []

    # Internet (simple ellipse)
    C.append(V('net', 'Internet', 300, 20, 60, 60,
        'ellipse;fillColor=#dae8fc;strokeColor=#6c8ebf;html=1;'
        'verticalLabelPosition=bottom;verticalAlign=top;align=center;'))

    # VPC group
    C.append(V('vpc', 'VPC  10.0.0.0/16', 60, 90, 560, 590,
        aws_group('group_vpc', '#8C4FFF', '#8C4FFF')))
    C.append(V('sub', 'Public Subnet  10.0.1.0/24', 100, 155, 480, 485,
        aws_group('group_public_subnet', '#00A86B', '#00A86B')))

    # Network path (vertical)
    C.append(V('igw',  'Internet Gateway', 300, 130, 60, 60, aws('internet_gateway',    '#8C4FFF')))
    C.append(V('eip',  'Elastic IP',       300, 270, 60, 60, aws('elastic_ip_address',  '#8C4FFF')))
    C.append(V('ec2',  'EC2 t3.small\n(k3s server)', 300, 390, 60, 60, aws('ec2',       '#ED7100')))
    C.append(V('ebsd', 'EBS /data\n20 GB', 185, 520, 60, 60, aws('ebs',                 '#7AA116')))
    C.append(V('ebss', 'EBS /srv\n20 GB',  400, 520, 60, 60, aws('ebs',                 '#7AA116')))

    C.append(V('sg', 'Security Group\nHTTP 80 · HTTPS 443 · SSH 22',
               108, 385, 155, 48,
               'rounded=1;fillColor=#d5e8d4;strokeColor=#82b366;align=left;html=1;'
               'verticalAlign=middle;spacingLeft=6;fontSize=9;'))

    # Services background
    C.append(V('svc_bg', 'AWS Services', 690, 90, 560, 590,
               'rounded=1;fillColor=#f5f5f5;strokeColor=#cccccc;html=1;'
               'verticalAlign=top;align=center;spacingTop=8;fontStyle=1;fontSize=12;'))

    # Services col-B (x=730)
    C.append(V('ecr',    'ECR',             730, 140, 60, 60, aws('ecr',             '#ED7100')))
    C.append(V('s3u',    'S3\nUser Files',  730, 280, 60, 60, aws('s3',              '#7AA116')))
    C.append(V('s3t',    'S3\nTF State',    730, 410, 60, 60, aws('s3',              '#7AA116')))
    C.append(V('ssm',    'Systems Manager', 730, 540, 60, 60, aws('systems_manager', '#E7157B')))

    # Services col-C (x=920)
    C.append(V('sec',    'Secrets Manager', 920, 140, 60, 60, aws('secrets_manager',        '#BF0816')))
    C.append(V('kms',    'KMS',             920, 280, 60, 60, aws('key_management_service', '#BF0816')))
    C.append(V('iam',    'IAM Roles',       920, 410, 60, 60, aws('role',                   '#BF0816')))

    # GitHub Actions (label inside box — white text visible on dark background)
    C.append(V('gh', 'GitHub\nActions', 1110, 200, 80, 55,
               'rounded=1;fillColor=#24292E;fontColor=#ffffff;strokeColor=#555555;html=1;'
               'whiteSpace=wrap;align=center;verticalAlign=middle;fontStyle=1;'))

    # ── Automation section ─────────────────────────────────────────────────────
    C.append(V('auto_bg', 'Cost Control and Automation', 60, 740, 1290, 450, SECTION))

    # Row 1 – inactivity (y=800)
    C.append(V('cw',    'CloudWatch\nAlarm',        130, 800, 60, 60, aws('cloudwatch',  '#E7157B')))
    C.append(V('snsi',  'SNS\nInactivity',           330, 800, 60, 60, aws('sns',         '#E7157B')))
    C.append(V('loff',  'Lambda\nauto_off',          530, 800, 60, 60, aws('lambda',      '#ED7100')))

    # Row 2 – daily schedule (y=920, feeds same lam_off from below)
    C.append(V('eb',    'EventBridge\nSchedule',     130, 920, 60, 60, aws('eventbridge', '#E7157B')))

    # Row 3 – budget (y=1040)
    C.append(V('bud',   'AWS Budgets',               130, 1040, 60, 60, aws('budgets',    '#E7157B')))
    C.append(V('snsa',  'SNS Alerts',                330, 1040, 60, 60, aws('sns',        '#E7157B')))
    C.append(V('ldes',  'Lambda\nauto_destroy',      530, 1040, 60, 60, aws('lambda',     '#ED7100')))

    # Lambda auto_on (manual, row 2 right side)
    C.append(V('lon',   'Lambda\nauto_on\n(manual)', 530, 920, 60, 60,  aws('lambda',     '#ED7100')))

    # EC2 reference (right of all lambdas, vertically centred between rows 1-3)
    C.append(V('ec2r',  'EC2\n(target)', 750, 900, 60, 60, aws('ec2', '#ED7100')))

    # ── Edges ──────────────────────────────────────────────────────────────────
    # Internet path
    C.append(E('e1', 'net',  'igw',  '',          D))
    C.append(E('e2', 'igw',  'eip',  '',          D))
    C.append(E('e3', 'eip',  'ec2',  '',          D))
    C.append(E('e4', 'ec2',  'ebsd', '',          orth(0.3,1, 0.5,0)))
    C.append(E('e5', 'ec2',  'ebss', '',          orth(0.7,1, 0.5,0)))

    # EC2 → services (exit right at different y, all go right into services col)
    C.append(E('e6',  'ec2', 'ecr',  'pull',      orth(1,0.2, 0,0.5)))
    C.append(E('e7',  'ec2', 's3u',  'files',     orth(1,0.5, 0,0.5)))
    C.append(E('e8',  'ec2', 'ssm',  'cmds',      orth(1,0.8, 0,0.5)))

    # GitHub CI/CD
    C.append(E('e9',  'gh', 'ecr',  'push image',  orth(0,0.5, 0.5,0)))
    C.append(E('e10', 'gh', 'ssm',  'deploy cmd',  orth(0,0.5, 0.5,0)))

    # Automation row 1
    C.append(E('e11', 'cw',   'snsi', '',          R))
    C.append(E('e12', 'snsi', 'loff', '',          orth(1,0.5, 0,0.3)))
    C.append(E('e13', 'eb',   'loff', '',          orth(1,0.5, 0,0.7)))

    # Automation row 3
    C.append(E('e14', 'bud',  'snsa', '',          R))
    C.append(E('e15', 'snsa', 'ldes', '',          R))

    # Lambda → EC2 ref (enter at different y to avoid crossing)
    C.append(E('e16', 'loff', 'ec2r', 'hibernate', orth(1,0.5, 0,0.2)))
    C.append(E('e17', 'lon',  'ec2r', 'start',     orth(1,0.5, 0,0.5)))
    C.append(E('e18', 'ldes', 'ec2r', 'terminate', orth(1,0.5, 0,0.8)))

    return build_xml('Infrastructure', C, pw=1450, ph=1260)


# ══════════════════════════════════════════════════════════════════════════════
# DIAGRAM 2 — k3s Architecture
# ══════════════════════════════════════════════════════════════════════════════
#
# Left column: external actors (Browser, ECR)
# Main: EC2 host container
#   ├─ Runtime row: k3s-server, containerd, ECR-cred-cron, registries.yaml
#   ├─ kube-system namespace: Traefik, HelmChartConfig, ACME PVC, CoreDNS, LPP
#   └─ filebrowser namespace: Ingress→Svc→STS→Pod  ConfigMap  PVC×2
# Below EC2: EBS volumes (PVC binds)

def diagram2():
    C = []

    # External actors
    C.append(V('browser', 'Browser\n(HTTPS)', 30, 390, 60, 60,
        'shape=mxgraph.cisco.computers_and_peripherals.pc;fillColor=#dae8fc;strokeColor=#6c8ebf;'
        'verticalLabelPosition=bottom;verticalAlign=top;align=center;html=1;'))
    C.append(V('dns', 'Elastic IP\nLet\'s Encrypt TLS', 30, 260, 100, 55,
        'rounded=1;fillColor=#fff2cc;strokeColor=#d6b656;html=1;align=center;'))
    C.append(V('ecr_x', 'ECR', 30, 120, 60, 60, aws('ecr', '#ED7100')))

    # EC2 host container
    C.append(V('host', 'EC2 t3.small  —  Host OS (Ubuntu)', 200, 40, 1160, 820,
        'swimlane;startSize=30;fillColor=#f8f8f8;strokeColor=#aaaaaa;rounded=1;arcSize=1;fontStyle=1;'))

    # Runtime row inside host (relative to host)
    rt = 'rounded=1;whiteSpace=wrap;html=1;fillColor=#ffe6cc;strokeColor=#d6b656;fontSize=10;'
    C.append(V('k3sp',  'k3s-server',       20,  50, 110, 45, rt, 'host'))
    C.append(V('ctrd',  'containerd (CRI)', 155, 50, 120, 45, rt, 'host'))
    C.append(V('cron',  'ECR cred cron\n(every 6h)', 300, 50, 120, 45, rt, 'host'))
    C.append(V('regy',  'registries.yaml\n(ECR mirror)', 445, 50, 130, 45, rt, 'host'))

    # kube-system namespace
    C.append(V('ns_sys', 'kube-system', 20, 120, 560, 290,
        'swimlane;startSize=25;fillColor=#e8f4fd;strokeColor=#5B9BD5;'
        'rounded=1;arcSize=3;fontSize=11;fontStyle=3;', 'host'))

    C.append(V('traefik', 'Traefik\nLoadBalancer\n:80/:443',  20, 45,  110, 80,
        aws('elastic_load_balancing', '#326CE5'), 'ns_sys'))
    C.append(V('helm',   'HelmChartConfig\n(ACME / TLS)',   160, 45, 110, 80, K_CM,  'ns_sys'))
    C.append(V('acme',   'PVC\n(ACME certs)',               300, 45, 100, 80, K_PVC, 'ns_sys'))
    C.append(V('coredns','CoreDNS',                          20, 170, 110, 65, K_DEP, 'ns_sys'))
    C.append(V('lpp',   'local-path\nprovisioner',          160, 170, 120, 65, K_DEP, 'ns_sys'))

    # filebrowser namespace
    C.append(V('ns_fb', 'filebrowser', 20, 435, 1120, 360,
        'swimlane;startSize=25;fillColor=#f0fff0;strokeColor=#82b366;'
        'rounded=1;arcSize=3;fontSize=11;fontStyle=3;', 'host'))

    iw = 100; ih = 65; iy = 45
    C.append(V('ing',  'Ingress\n(HTTPS)',     20,  iy, iw, ih, K_ING, 'ns_fb'))
    C.append(V('svc',  'Service\nClusterIP',  145, iy, iw, ih, K_SVC, 'ns_fb'))
    C.append(V('sts',  'StatefulSet',         270, iy, iw, ih, K_STS, 'ns_fb'))
    C.append(V('pod',  'Pod\nfilebrowser',    395, iy, iw, ih, K_POD, 'ns_fb'))
    C.append(V('cfg',  'ConfigMap\nconfig.yaml', 520, iy, iw, ih, K_CM,  'ns_fb'))
    C.append(V('pvcd', 'PVC /data\n(20 GB)',  680, iy, iw, ih, K_PVC, 'ns_fb'))
    C.append(V('pvcs', 'PVC /srv\n(20 GB)',   810, iy, iw, ih, K_PVC, 'ns_fb'))

    C.append(V('cspec',
        'image: ECR/filebrowser:latest  |  port: 8080  |  env: FILEBROWSER_*',
        395, 160, 430, 38,
        'rounded=1;fillColor=#fff2cc;strokeColor=#d6b656;html=1;align=left;'
        'verticalAlign=middle;spacingLeft=6;fontSize=10;', 'ns_fb'))

    # EBS volumes below host
    C.append(V('ebsd2', 'EBS /data\n(BoltDB + config)', 560, 900, 90, 60, aws('ebs', '#7AA116')))
    C.append(V('ebss2', 'EBS /srv\n(user files)',        710, 900, 90, 60, aws('ebs', '#7AA116')))

    # ── Edges ──────────────────────────────────────────────────────────────────
    C.append(E('ex1', 'browser', 'dns',     'HTTPS',      orth(0.5,0, 0.5,1)))
    C.append(E('ex2', 'dns',    'traefik',  'route',
        'edgeStyle=orthogonalEdgeStyle;rounded=0;html=1;'
        'exitX=1;exitY=0.5;exitDx=0;exitDy=0;'))
    C.append(E('ex3', 'ecr_x', 'ctrd',     'pull image', R))
    C.append(E('ex4', 'traefik','ing',      '',            R))
    C.append(E('ex5', 'ing',   'svc',       '',            R))
    C.append(E('ex6', 'svc',   'sts',       '',            R))
    C.append(E('ex7', 'sts',   'pod',       '',            R))
    C.append(E('ex8', 'pod',   'cfg',       'reads',       R))
    C.append(E('ex9', 'pod',   'pvcd',      'mounts',      orth(0.5,1, 0.5,0)))
    C.append(E('ex10','pod',   'pvcs',      'mounts',      orth(0.5,1, 0.5,0)))
    C.append(E('ex11','pvcd',  'ebsd2',     'binds',       D))
    C.append(E('ex12','pvcs',  'ebss2',     'binds',       D))

    return build_xml('k3s Architecture', C, pw=1450, ph=1020)


# ══════════════════════════════════════════════════════════════════════════════
# DIAGRAM 3 — Overall Design (3 swimlanes)
# ══════════════════════════════════════════════════════════════════════════════

def diagram3():
    C = []

    OW = 1700   # outer width
    LH_AB = 240   # lane height for CI/CD + User Access
    LH_C  = 380   # taller for Cost Control (3 rows with AWS icons + labels)
    HDR = 28
    Lane = LH_AB + HDR

    # Outer container
    total_h = Lane * 2 + (LH_C + HDR) + HDR + 20
    C.append(V('outer', 'Application Design', 20, 20, OW, total_h,
        'swimlane;startSize=30;fillColor=#f5f5f5;strokeColor=#999;'
        'rounded=1;arcSize=1;fontStyle=1;fontSize=14;'))

    # ── Lane A: CI/CD ──────────────────────────────────────────────────────────
    C.append(V('la', 'CI/CD Pipeline', 0, HDR, OW, Lane,
        'swimlane;startSize=25;fillColor=#dae8fc;strokeColor=#6c8ebf;fontStyle=3;', 'outer'))

    ix = [30, 170, 330, 510, 690, 880, 1060]  # x positions for lane A items
    ay = HDR + 20

    C.append(V('dev',  'Developer',      ix[0], ay, 60, 60,
        'shape=mxgraph.cisco.computers_and_peripherals.pc;fillColor=#fff;strokeColor=#aaa;'
        'verticalLabelPosition=bottom;verticalAlign=top;align=center;html=1;', 'la'))
    C.append(V('git',  'GitHub\nRepo',   ix[1], ay, 60, 60,
        'rounded=1;fillColor=#24292E;fontColor=#fff;strokeColor=#555;html=1;'
        'whiteSpace=wrap;align=center;verticalAlign=middle;fontStyle=1;', 'la'))
    C.append(V('gha',  'GitHub Actions\nWorkflow', ix[2], ay, 80, 60,
        aws('developer_tools', '#C7131F'), 'la'))
    C.append(V('ecra', 'ECR\n(image push)', ix[3], ay, 60, 60, aws('ecr', '#ED7100'), 'la'))
    C.append(V('ssma', 'SSM Send\nCommand', ix[4], ay, 60, 60, aws('systems_manager', '#E7157B'), 'la'))
    C.append(V('k3sa', 'kubectl apply\nConfigMap + rollout', ix[5], ay, 100, 60,
        'rounded=1;fillColor=#fff2cc;strokeColor=#d6b656;html=1;whiteSpace=wrap;', 'la'))
    C.append(V('poda', 'New Pod\n(latest image)', ix[6], ay, 60, 60, K_POD, 'la'))

    C.append(E('la1', 'dev',  'git',  'git push',    R, 'la'))
    C.append(E('la2', 'git',  'gha',  'trigger',     R, 'la'))
    C.append(E('la3', 'gha',  'ecra', 'docker push', R, 'la'))
    C.append(E('la4', 'gha',  'ssma', 'send-command',orth(0.5,1, 0.5,0), 'la'))
    C.append(E('la5', 'ssma', 'k3sa', '',             R, 'la'))
    C.append(E('la6', 'k3sa', 'poda', 'rollout',      R, 'la'))

    # ── Lane B: User Access ────────────────────────────────────────────────────
    C.append(V('lb', 'User Access', 0, HDR + Lane, OW, Lane,
        'swimlane;startSize=25;fillColor=#d5e8d4;strokeColor=#82b366;fontStyle=3;', 'outer'))


    by = HDR + 20
    C.append(V('usr',  'User\n(Browser)',   30,  by, 60, 60,
        'shape=mxgraph.cisco.computers_and_peripherals.pc;fillColor=#fff;strokeColor=#aaa;'
        'verticalLabelPosition=bottom;verticalAlign=top;align=center;html=1;', 'lb'))
    C.append(V('tls',  'HTTPS\nLet\'s Encrypt', 180, by, 70, 60,
        'rounded=1;fillColor=#fff2cc;strokeColor=#d6b656;html=1;whiteSpace=wrap;', 'lb'))
    C.append(V('trb',  'Traefik\nIngress LB', 340, by, 70, 60,
        aws('elastic_load_balancing', '#6666FF'), 'lb'))
    C.append(V('svcb', 'K8s Service\nClusterIP', 510, by, 70, 60, K_SVC, 'lb'))
    C.append(V('podb', 'Pod\n(Go API + Vue.js)', 680, by, 80, 60, K_POD, 'lb'))
    C.append(V('bolt', 'BoltDB\n(/data/filebrowser.db)', 870, by-5, 90, 65,
        'shape=mxgraph.flowchart.database;whiteSpace=wrap;html=1;fillColor=#fff2cc;'
        'strokeColor=#d6b656;verticalLabelPosition=bottom;verticalAlign=top;align=center;', 'lb'))
    C.append(V('fsto', 'File Storage\n(/srv)', 1080, by, 60, 60, aws('ebs', '#7AA116'), 'lb'))

    C.append(E('lb1', 'usr',  'tls',  '',             R, 'lb'))
    C.append(E('lb2', 'tls',  'trb',  '',             R, 'lb'))
    C.append(E('lb3', 'trb',  'svcb', '',             R, 'lb'))
    C.append(E('lb4', 'svcb', 'podb', '',             R, 'lb'))
    C.append(E('lb5', 'podb', 'bolt', 'read/write',   R, 'lb'))
    C.append(E('lb6', 'podb', 'fsto', 'serve/upload', orth(0.5,1, 0.5,0), 'lb'))

    # ── Lane C: Cost Control ───────────────────────────────────────────────────
    C.append(V('lc', 'Cost Control', 0, HDR + Lane*2, OW, LH_C + HDR,
        'swimlane;startSize=25;fillColor=#ffe6cc;strokeColor=#d6b656;fontStyle=3;', 'outer'))

    # Strict left→right, 4 columns, no cross-row connections
    # Row spacing: 100px between rows so AWS icon + label (60+35) don't overlap
    # Col1(x=30) triggers, Col2(x=230) SNS, Col3(x=420) Lambda, Col4(x=640) EC2 ref
    # 3 rows × 100px + top padding 30 = 330px → use LH=360 for this lane

    cy = HDR + 20   # first row top
    sp = 105        # row spacing

    C.append(V('cwc',  'CloudWatch\nAlarm',          30, cy,      60, 60, aws('cloudwatch',  '#E7157B'), 'lc'))
    C.append(V('ebc',  'EventBridge\nSchedule',      30, cy+sp,   60, 60, aws('eventbridge', '#E7157B'), 'lc'))
    C.append(V('budc', 'AWS Budgets',                30, cy+sp*2, 60, 60, aws('budgets',     '#E7157B'), 'lc'))

    C.append(V('snic', 'SNS Inactivity', 230, cy,      60, 60, aws('sns', '#E7157B'), 'lc'))
    C.append(V('snac', 'SNS Alerts',     230, cy+sp*2, 60, 60, aws('sns', '#E7157B'), 'lc'))

    C.append(V('lofc', 'Lambda\nauto_off',     420, cy,         60, 60, aws('lambda', '#ED7100'), 'lc'))
    C.append(V('lonc', 'Lambda\nauto_on',      420, cy+sp,      60, 60, aws('lambda', '#ED7100'), 'lc'))
    C.append(V('ldec', 'Lambda\nauto_destroy', 420, cy+sp*2,    60, 60, aws('lambda', '#ED7100'), 'lc'))

    # EC2 ref centred vertically between row 1 and row 3
    C.append(V('ec2c', 'EC2\n(target)', 640, cy+sp, 80, 80, aws('ec2', '#ED7100'), 'lc'))

    C.append(E('lc1', 'cwc',  'snic', '',          R, 'lc'))
    C.append(E('lc2', 'snic', 'lofc', '',          R, 'lc'))
    C.append(E('lc3', 'ebc',  'lofc', '',          orth(1,0.5, 0,0.7), 'lc'))
    C.append(E('lc4', 'budc', 'snac', '',          R, 'lc'))
    C.append(E('lc5', 'snac', 'ldec', '',          R, 'lc'))
    C.append(E('lc6', 'lofc', 'ec2c', 'hibernate', orth(1,0.5, 0,0.2), 'lc'))
    C.append(E('lc7', 'lonc', 'ec2c', 'start',     orth(1,0.5, 0,0.5), 'lc'))
    C.append(E('lc8', 'ldec', 'ec2c', 'terminate', orth(1,0.5, 0,0.8), 'lc'))

    return build_xml('Overall Design', C, pw=1750, ph=1100)


# ── Main ──────────────────────────────────────────────────────────────────────
if __name__ == '__main__':
    import os
    base = os.path.dirname(os.path.abspath(__file__))
    for fname, fn in [
        ('1_infrastructure.drawio',   diagram1),
        ('2_k3s_architecture.drawio', diagram2),
        ('3_overall_design.drawio',   diagram3),
    ]:
        xml = fn()
        with open(os.path.join(base, fname), 'w', encoding='utf-8') as f:
            f.write(xml)
        print(f'Written: {fname}')
