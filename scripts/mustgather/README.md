# IBM Cloud Pak for Business Automation MustGather

This repository contains the MustGather tool and Health Check scripts that IBM Support might ask you to run to collect diagnostic data from your Red Hat OpenShift for IBM Cloud Pak for Business Automation.

## Quick start

Log in to your cluster, then run the `cp4ba` module from the `scripts/mustgather` folder of cert-kubernetes:

```bash
oc login --server=<api-server-url> --token=<token>
cd cert-kubernetes/scripts/mustgather
./mustgather.sh -m cp4ba -n <namespace>
```

Run `./mustgather.sh -h` to list all options and modules.

## Full documentation

For requirements, the command reference, modules, examples, how to review the Health Check report, and troubleshooting, see:

**[IBM Cloud Pak for Business Automation MustGather: Using the MustGather tool and Health Check report](https://www.ibm.com/support/pages/node/7296632)**
