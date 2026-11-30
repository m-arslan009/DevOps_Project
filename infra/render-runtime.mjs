import { readFileSync } from 'node:fs';
import { stdout } from 'node:process';
import { URL } from 'node:url';

function read(path) {
  return readFileSync(new URL(path, import.meta.url), 'utf8').replaceAll('\r\n', '\n');
}

const foundation = JSON.parse(read('./phase3-foundation.json'));
const runtime = JSON.parse(read('./phase4-runtime.json'));
const resources = { ...foundation.Resources, ...runtime.Resources };

const ref = (name) => ({ Ref: name });
const whenFleet = (enabled, disabled = ref('AWS::NoValue')) => ({
  'Fn::If': ['HasFleet', enabled, disabled],
});

resources.NatHost.Properties.UserData = { 'Fn::Base64': read('./nat-user-data.sh') };
resources.LaunchTemplate.Properties.LaunchTemplateData.UserData = {
  'Fn::Base64': read('./user-data.sh').replace('__TASKBOARD_COMPOSE__', () =>
    read('./docker-compose.prod.yml').trimEnd(),
  ),
};

const asg = resources.StagedAsg;
// Activate the fleet only after the separate prepared stack update completes.
asg.Properties.TargetGroupARNs = whenFleet([
  ref('FrontendTargetGroup'),
  ref('BackendTargetGroup'),
]);
asg.Properties.HealthCheckType = whenFleet('ELB', 'EC2');
asg.Properties.HealthCheckGracePeriod = whenFleet(360);
asg.Properties.DefaultInstanceWarmup = whenFleet(90);
asg.Properties.MinSize = whenFleet('2', '0');
asg.Properties.MaxSize = whenFleet('4', '0');
asg.Properties.DesiredCapacity = whenFleet(ref('AWS::NoValue'), '0');
asg.Metadata['com.aws.cloudformation.Context'] = {
  why: 'Reuse the inactive group and launch two private hosts after runtime dependencies exist.',
  must: [
    'Keep zero capacity until scanned digests exist. Allow one surge host at baseline.',
  ],
};

const deployPolicy =
  resources.DeploymentRole.Properties.Policies[0].PolicyDocument.Statement;
const parameterAccess = deployPolicy.find((statement) =>
  statement.Action.includes('ssm:PutParameter'),
);
parameterAccess.Resource = parameterAccess.Resource.filter((arn) =>
  arn['Fn::Sub'].includes('/backend/'),
);
const refreshAccess = deployPolicy.find((statement) =>
  statement.Action.includes('autoscaling:StartInstanceRefresh'),
);
refreshAccess.Action = refreshAccess.Action.filter(
  (action) => action !== 'autoscaling:RollbackInstanceRefresh',
);
deployPolicy.push({
  Effect: 'Allow',
  Action: [
    'elasticloadbalancing:DescribeTargetHealth',
    'ssm:DescribeInstanceInformation',
  ],
  Resource: '*',
});

const ec2Policy = resources.Ec2Role.Properties.Policies.flatMap(
  (policy) => policy.PolicyDocument.Statement,
);
const releaseRead = ec2Policy.find(
  (statement) => statement.Action === 'ssm:GetParameter',
);
releaseRead.Resource = releaseRead.Resource.filter((arn) =>
  arn['Fn::Sub'].includes('/backend/'),
);

stdout.write(
  JSON.stringify({
    ...foundation,
    Description: 'TaskBoard Phase 3 foundation with staged Phase 4 runtime in Sydney.',
    Parameters: { ...foundation.Parameters, ...runtime.Parameters },
    Conditions: runtime.Conditions,
    Resources: resources,
    Outputs: { ...foundation.Outputs, ...runtime.Outputs },
  }),
);
