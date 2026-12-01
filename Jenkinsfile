// The Chai Stall pipeline on Jenkins (declarative Pipeline as Code).
// test -> [secret scan || helm lint] -> build -> scan -> smoke test -> push -> staging -> approval -> production
pipeline {
  agent any                                  // run on the Jenkins machine itself (pro: separate agents, see guide 12.2)

  options {
    skipDefaultCheckout()                    // we check out in our own stage, so it shows in the stage view
    timestamps()
    ansiColor('xterm')
    timeout(time: 30, unit: 'MINUTES')       // a stuck build is killed, never blocks forever
    disableConcurrentBuilds()                // two deploys at once would fight over the same release
    buildDiscarder(logRotator(numToKeepStr: '20'))
  }

  parameters {
    choice(name: 'SCAN_MODE', choices: ['report', 'enforce', 'skip'],
           description: 'report = show CRITICAL vulnerabilities but never block; enforce = a CRITICAL one fails the build; skip = no scan')
    booleanParam(name: 'REQUIRE_APPROVAL', defaultValue: true,
                 description: 'Ask a human before touching production')
  }

  environment {
    TAG       = "1.0.${env.BUILD_NUMBER}"            // every build gets a new version
    PUSH_REPO = 'localhost:5000/chai-stall'          // where Docker pushes (section 5.2)
    PULL_REPO = 'localhost:30500/chai-stall'         // where the Kubernetes nodes pull from
    SMOKE     = "chai-smoke-${env.BUILD_NUMBER}"     // name of the throw-away smoke-test container
  }

  stages {
    stage('Checkout') {
      steps {
        checkout scm
        sh 'git log -1 --pretty="commit %h by %an: %s"'
      }
    }

    stage('Unit tests') {
      steps {
        dir('app') {
          // keep the exit code: piping into tee would hide a failure
          sh 'rc=0; python3 -m unittest discover -s tests -v > ../test-output.txt 2>&1 || rc=$?; cat ../test-output.txt; exit $rc'
        }
      }
    }

    stage('Quality gates') {
      parallel {
        stage('Secret scan') {
          steps { sh 'bash ci/scripts/secret-scan.sh app chart' }
        }
        stage('Helm lint') {
          steps {
            sh '''
              helm lint chart/chai-stall --set image.tag=$TAG
              helm template chai-stall chart/chai-stall -f chart/chai-stall/values-prod.yaml --set image.tag=$TAG > /dev/null
            '''
          }
        }
      }
    }

    stage('Build image') {
      steps { sh 'docker build --build-arg APP_VERSION=$TAG -t $PUSH_REPO:$TAG app' }
    }

    stage('Scan image (Trivy)') {
      when { expression { params.SCAN_MODE != 'skip' } }
      steps {
        sh '''
          EXIT=0; [ "${SCAN_MODE:-report}" = enforce ] && EXIT=1
          docker run --rm -v /var/run/docker.sock:/var/run/docker.sock -v trivy-cache:/root/.cache \
            aquasec/trivy:0.58.1 image --no-progress --severity CRITICAL --exit-code $EXIT $PUSH_REPO:$TAG
        '''
      }
    }

    stage('Smoke test the image') {
      steps {
        sh '''
          docker run -d --name $SMOKE $PUSH_REPO:$TAG
          for i in $(seq 1 20); do
            docker exec $SMOKE python -c "import urllib.request; urllib.request.urlopen('http://127.0.0.1:8080/readyz')" && break
            sleep 1
          done
          docker exec $SMOKE python -c "import json, urllib.request; i = json.load(urllib.request.urlopen('http://127.0.0.1:8080/api/info')); print(i); assert i['version'] == '$TAG'"
        '''
      }
    }

    stage('Push image') {
      steps { sh 'docker push $PUSH_REPO:$TAG' }
    }

    stage('Record the artifact') {
      steps {
        sh '''
          DIGEST=$(docker inspect --format '{{index .RepoDigests 0}}' $PUSH_REPO:$TAG)
          printf '{"version":"%s","image":"%s:%s","digest":"%s","commit":"%s","build":"%s"}\n' \
            "$TAG" "$PULL_REPO" "$TAG" "$DIGEST" "$(git rev-parse --short HEAD)" "$BUILD_NUMBER" | tee build-info.json
        '''
        archiveArtifacts artifacts: 'build-info.json, test-output.txt', fingerprint: true
      }
    }

    stage('Deploy to staging') {
      steps {
        withCredentials([file(credentialsId: 'kubeconfig', variable: 'KUBECONFIG')]) {
          sh 'bash ci/scripts/deploy.sh staging $PULL_REPO $TAG'
        }
      }
    }

    stage('Approval') {
      when { expression { params.REQUIRE_APPROVAL != false } }
      steps {
        timeout(time: 15, unit: 'MINUTES') {
          input message: "Staging runs ${TAG}. Ship it to production?", ok: 'Ship it'
        }
      }
    }

    stage('Deploy to production') {
      steps {
        withCredentials([file(credentialsId: 'kubeconfig', variable: 'KUBECONFIG')]) {
          sh 'bash ci/scripts/deploy.sh prod $PULL_REPO $TAG'
        }
      }
    }
  }

  post {
    always  { sh 'docker rm -f $SMOKE >/dev/null 2>&1 || true' }
    success { echo "✅ ${TAG} is live in stall-prod:  kubectl -n stall-prod get deploy,pods" }
    failure { echo '❌ Build failed: open the FIRST red stage. A failed deploy printed its evidence (the ──── sections) before rolling back.' }
  }
}
