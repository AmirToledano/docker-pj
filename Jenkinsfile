def appname = "docker-pj"
def repo = "amirtoledano"
def appimage = "${repo}/${appname}"
def apptag = "${env.BUILD_NUMBER}"

podTemplate(containers: [
      containerTemplate(name: 'jnlp', image: 'jenkins/inbound-agent', ttyEnabled: true),
      containerTemplate(name: 'docker', image: 'docker:dind', ttyEnabled: true, privileged: true),
      containerTemplate(name: 'trivy', image: 'aquasec/trivy:latest', command: 'cat', ttyEnabled: true),
      containerTemplate(name: 'helm', image: 'alpine/helm:latest', command: 'cat', ttyEnabled: true)
  ])
  {
    node(POD_LABEL) {
        stage('checkout') {
            container('jnlp') {
              sh '/usr/bin/git config --global http.sslVerify false'
              checkout scm
            }
        }

        parallel(
            'FS Scan': {
                stage('FS Scan') {
                    container('trivy') {
                        echo "Running Trivy File System scan..."
                        sh "trivy fs ."
                    }
                }
            },
            'Build': {
                stage('Build Image') {
                    container('docker') {
                        echo "Waiting for Docker daemon to start..."
                        sleep 5

                        echo "Building docker image..."
                        sh "docker build -t ${appimage}:${apptag} ."
                        sh "docker tag ${appimage}:${apptag} ${appimage}:latest"

                        echo "Saving image to tarball for scanning..."
                        sh "docker save -o image.tar ${appimage}:${apptag}"
                    }
                }
            }
        )

        stage('Image Scan') {
            container('trivy') {
                echo "Running Trivy Image scan..."
                sh "trivy image --input image.tar"
            }
        }

        stage('push') {
            container('docker') {
              echo "Pushing docker image to DockerHub..."
              withCredentials([usernamePassword(credentialsId: 'dockerhub-creds', passwordVariable: 'DOCKER_PASSWORD', usernameVariable: 'DOCKER_USERNAME')]) {
                  sh "echo \$DOCKER_PASSWORD | docker login -u \$DOCKER_USERNAME --password-stdin"
                  sh "docker push ${appimage}:${apptag}"
                  sh "docker push ${appimage}:latest"
              }
            }
        }

        stage('Deploy') {
            container('helm') {
                echo "Generating Helm template..."
                sh "helm template ${appname} ./helmchart > ${appname}.yaml"
                sh "ls -l ${appname}.yaml"
            }
        }

        stage('Update GitOps') {
            withCredentials([usernamePassword(credentialsId: 'github-creds', usernameVariable: 'GIT_USER', passwordVariable: 'GIT_TOKEN')]) {
                container('jnlp') {
                    echo "Cloning GitOps repo and setting image tag to ${apptag}..."
                    sh '''
                        rm -rf gitops
                        git clone https://$GIT_USER:$GIT_TOKEN@github.com/AmirToledano/gitops.git gitops
                        for ENV in dev qa prd; do
                            sed -i 's/tag: .*/tag: "'"$BUILD_NUMBER"'"/' gitops/docker-pj/helmchart/env/$ENV/values.yaml
                        done
                    '''
                }
                container('helm') {
                    echo "Validating Helm values for each environment..."
                    sh '''
                        for ENV in dev qa prd; do
                            helm template docker-pj gitops/docker-pj/helmchart -f gitops/docker-pj/helmchart/env/$ENV/values.yaml > /dev/null
                            echo "$ENV: OK"
                        done
                    '''
                }
                container('jnlp') {
                    echo "Pushing new tag to GitOps repo..."
                    sh '''
                        cd gitops
                        git config user.name "Jenkins"
                        git config user.email "jenkins@docker-pj.local"
                        git add docker-pj/helmchart/env/
                        git commit -m "docker-pj: update image tag to $BUILD_NUMBER [skip ci]" || echo "Nothing to commit"
                        git push https://$GIT_USER:$GIT_TOKEN@github.com/AmirToledano/gitops.git HEAD:main
                    '''
                }
            }
        }
    }
}
