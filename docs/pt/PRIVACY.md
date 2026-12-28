# Política de privacidade

<p align="center">
  <a href="../../PRIVACY.md">English</a> ·
  <a href="../bg/PRIVACY.md">Български</a> ·
  <a href="../de/PRIVACY.md">Deutsch</a> ·
  <a href="../es/PRIVACY.md">Español</a> ·
  <a href="../fi/PRIVACY.md">Suomi</a> ·
  <a href="../fr/PRIVACY.md">Français</a> ·
  <a href="../it/PRIVACY.md">Italiano</a> ·
  <a href="../ja/PRIVACY.md">日本語</a> ·
  <a href="../ko/PRIVACY.md">한국어</a> ·
  <strong>Português (Brasil)</strong> ·
  <a href="../ru/PRIVACY.md">Русский</a> ·
  <a href="../uk/PRIVACY.md">Українська</a> ·
  <a href="../zh-Hans/PRIVACY.md">简体中文</a>
</p>

<p align="center">
  <a href="README.md">Mapsake</a> · <a href="CONTRIBUTING.md">Contribuir</a> · <a href="SECURITY.md">Segurança</a>
</p>

**Seu histórico de viagens é seu.**

Última atualização: 28 de dezembro de 2026 · [mapsake.app/privacy](https://mapsake.app/pt/privacy)

**A versão mais curta:** O Mapsake é um aplicativo focado na privacidade que funciona localmente. Seu registro de viagem autorizado é armazenado no seu dispositivo e, quando disponível, no seu banco de dados iCloud privado. Os recursos opcionais de compartilhamento, feedback, enriquecimento, importação e acesso remoto à IA estão desativados ou iniciados pelo usuário e são descritos abaixo. O aplicativo não contém nenhum SDK de publicidade, não requer uma conta Mapsake e não vende seus dados.

## O que o aplicativo armazena e onde.

Tudo o que você cria no aplicativo: os locais que você marca como **visitado**, **vivido**, ou **próximo**,, juntamente com datas, notas, viagens, configurações e dados importados, é armazenado localmente no seu dispositivo. Quando o iCloud está disponível, o Mapsake também sincroniza registros compatíveis por meio do seu banco de dados privado do CloudKit, para que seus dispositivos Apple possam convergir para o mesmo registro. A Apple processa esses dados de acordo com os termos da Apple.

O Mapsake não mantém um banco de dados de desenvolvedores em texto não criptografado contendo o histórico de viagens de cada usuário. As credenciais do dispositivo e as preferências de segurança são armazenadas usando o armazenamento da plataforma Apple, como Keychain e UserDefaults. Seu dispositivo e iCloud são as fontes autoritárias, a menos que você use deliberadamente um dos recursos de compartilhamento ou serviço opcionais descritos abaixo.

## Fotos e localização.

Se você optar por importar locais da sua biblioteca de fotos, o aplicativo lê as informações de localização salvas com suas fotos para determinar onde elas foram tiradas. Isso acontece **no seu dispositivo**. Nunca recebemos suas fotos ou suas localizações. A conversão dessas localizações em nomes de lugares pode usar os próprios serviços da Apple, de acordo com os termos de privacidade da Apple.

## Histórico de movimento opcional

A partir do Mapsake 1.15, você pode habilitar o movimento separadamente no seu iPhone ou Apple Watch. Com a sua permissão de localização, ele registra observações de localização precisas, rotas, paradas, carimbos de data/hora, precisão e informações de movimento ou passos suportados, mesmo quando o aplicativo está em segundo plano. A gravação está desativada até que você a habilite. Você pode pausá-la e controlar a qualidade da captura e a retenção do armazenamento.

O histórico de movimento e os nomes de lugares privados são armazenados no seu dispositivo e sincronizados através do seu banco de dados privado do iCloud existente, quando disponível. As gravações são transferidas para o iPhone emparelhado e permanecem no Apple Watch até que o telefone confirme um salvamento duradouro. O Mapsake envia essas rotas ou nomes privados aos servidores do desenvolvedor somente se você anexar explicitamente dados detalhados de Movement ao feedback. Eles ficam fora de Amigos, mapas públicos, widgets e acesso de IA remota. O Maps utiliza os serviços da Apple de acordo com os termos da Apple; o movimento determina as etiquetas de cidade a partir de dados geográficos incluídos.

Se você escolher visitas automáticas ao Atlas, paradas significativas podem adicionar ou estender automaticamente os registros de lugares criados. Esses registros do Atlas seguem suas configurações de compartilhamento e acesso à IA existentes. Desativar as visitas automáticas mantém o histórico de movimento privado disponível sem criar novos registros do Atlas.

O histórico mais antigo pode manter rotas e estatísticas simplificadas ao longo do tempo, removendo alguns exemplos originais. Você pode exportar um backup ZIP completo do histórico de movimento, exportar rotas como GPX ou uma linha do tempo como CSV, excluir um período ou remover o histórico de movimento salvo. As exportações que incluem apenas lugares omitem as rotas de movimento e os nomes privados. Excluir o histórico de movimento preserva os registros do Atlas existentes; seus próprios backups exportados permanecem sob seu controle.

## Descreva com Apple Intelligence.

A partir do Mapsake 1.15, você pode descrever as alterações na função "Record" em dispositivos compatíveis e em idiomas suportados. Os modelos Foundation da Apple, executados no dispositivo, interpretam seu texto, a lista atual, a data, o idioma do aplicativo e quaisquer respostas a perguntas de esclarecimento. O Mapsake resolve os nomes dos locais a partir dos dados integrados e exibe uma visualização antes que você aprove uma alteração. Seu atlas e biblioteca de fotos salvos não são enviados para o modelo.

A entrada de voz começa quando você seleciona o microfone. O Mapsake requer reconhecimento de voz no dispositivo, não salva gravações e não faz upload de áudio. Ele finaliza uma solicitação após uma pausa e pode ouvir novamente se sua solicitação de voz precisar de esclarecimentos. Fechar a tela, cancelar ou sair do aplicativo interrompe a escuta. Você pode digitar em vez disso. Este recurso não habilita o Acesso à IA Remota ou se conecta a um provedor de IA de terceiros.

## Acesso remoto à IA

O acesso remoto à IA está desativado por padrão. Antes que ele possa ser habilitado, o Mapsake explica o fluxo de dados e solicita permissão explícita. Em seguida, você deve criar um código de pareamento exclusivo e usá-lo para conectar o ChatGPT, o Claude ou outro cliente compatível com o protocolo de contexto do modelo.

Enquanto estiver ativada, a Mapsake cria um modelo de leitura temporário que contém as categorias de viagem que você selecionou. Este modelo é criptografado no seu dispositivo e os fragmentos criptografados são armazenados no seu banco de dados iCloud CloudKit público por até 45 dias, substituindo as versões mais antigas à medida que o registro é alterado. Metadados, solicitações criptografadas, resultados e concessões de conexão permanecem apenas pelo tempo necessário para operar a conexão, expiram quando é prático e são removidos ou invalidados quando você desativa o acesso ou desconecta os assistentes.

Para uma solicitação autenticada, o serviço de relay do Mapsake descriptografa os dados selecionados na memória do servidor apenas pelo tempo necessário para atender essa solicitação e, em seguida, envia a resposta solicitada para o provedor de IA de terceiros ao qual você está conectado. O Mapsake não mantém um banco de dados separado do seu histórico de viagens em texto não criptografado. Uma vez que uma resposta chega ao seu provedor escolhido, esse provedor a processa de acordo com seus próprios termos de privacidade. Dados do chip do passaporte, imagens do passaporte, fotos originais e metadados de fotos brutos nunca são incluídos. Notas, contagens de fotos e datas, carimbos de passaporte, edições, importações e exportações têm controles separados.

A retransmissão requer dados filtrados por origem de uma versão compatível do Mapsake; versões mais antigas não podem fornecer dados de Acesso de IA Remoto. Os registros derivados do Google, os registros que combinam dados do Google com outras fontes e os registros cuja origem não pode ser verificada são excluídos das respostas, totais, edições, importações e exportações da IA. Apenas os registros elegíveis contribuem para os totais da IA, que, portanto, podem ser menores do que os totais em seu aplicativo.

As gravações remotas são enfileiradas e enviadas de volta ao Mapsake e verificadas em relação ao registro autorizado atual. As alterações confidenciais exigem uma confirmação exata e atualizada, as importações mostram uma visualização nativa antes de salvar, os conflitos manuais são preservados e a proteção de PIN de exportação ainda se aplica. Você pode desativar as permissões individuais, desconectar um cliente, desconectar todos os clientes ou desativar o acesso remoto à IA nas configurações.

## Serviços de rede opcionais

O Mapsake pode solicitar informações opcionais da Wikipedia, OEC e Open-Meteo após você habilitar esses recursos. Esses pedidos contêm o país, a cidade, as coordenadas ou qualquer outro local necessário para retornar o artigo, os fatos econômicos ou o clima solicitados, mas não enviam toda a sua carta ou biblioteca de fotos. Cada provedor processa as informações de rede comuns de acordo com seus próprios termos.

A conexão opcional da Frankfurter baixa uma tabela pública de taxas de câmbio apenas quando você atualiza. Seu valor, as moedas selecionadas e seus dados de viagem não são enviados. Você pode desativar essa conexão nas configurações e continuar usando as taxas baixadas anteriormente offline. A Frankfurter recebe informações de rede comuns, como seu endereço IP.

Se você conectar um servidor Immich auto-hospedado ou um provedor de importação compatível, o Mapsake entra em contato apenas com o serviço que você selecionou para o recurso que você solicita. Tokens de acesso e credenciais do servidor são armazenados no armazenamento protegido pela plataforma, quando suportado. Os dados importados são visualizados em antecipação e mesclados no registro autorizado do Mapsake; o provedor conectado permanece responsável por seus próprios serviços e práticas de privacidade.

Use HTTPS para o Immich sempre que possível. Se você escolher HTTP para um endereço IP privado da rede local, um endereço de loopback ou um nome `.local` que corresponda a um desses endereços, sua chave de API, os locais, as datas e as miniaturas das fotos serão transmitidos sem criptografia. Use HTTP apenas em redes confiáveis. O Mapsake nunca muda de HTTPS para HTTP nem segue redirecionamentos de um servidor Immich que usa HTTP.

## Google Agenda e fotos selecionadas do Google Drive

Se você conectar o Google Agenda, o Mapsake lerá sua lista de agendas para que você possa selecioná-las. Ele lê os próximos eventos dessas agendas, incluindo títulos, locais, datas, status e sua própria resposta de participação, para sugerir destinos para seus planos de viagem. Ele nunca cria, edita ou exclui eventos do Google.

Se você conectar o Google Drive, o seletor do Google limitará o acesso às fotos que você selecionar. O Mapsake lê metadados de localização, horário de captura, câmera e altitude, sem baixar imagens nem listar todo o seu Drive. Embora a permissão do Google para arquivos selecionados permita alterações nesses arquivos, o Mapsake a utiliza somente para ler metadados.

O processamento ocorre no seu dispositivo. Os títulos dos eventos e o texto da localização do evento são transitórios; eles não são armazenados nos recibos de sincronização nem enviados para os servidores do desenvolvedor. Os tokens permanecem apenas no Keychain do dispositivo. Os locais, as datas, as contagens de fotos e os recibos do calendário com hash podem ser armazenados em seu registro de viagem e sincronizados por meio do seu banco de dados privado do iCloud. O compartilhamento e as exportações locais seguem seus próprios controles. Os dados derivados do Google são excluídos do Acesso de IA Remoto, conforme descrito acima.

### Quem recebe os dados do Google

A Apple processa os locais, as datas, as contagens de fotos e os registos de sincronização importados para a sincronização privada com o iCloud. Se escolher Amigos, ligações públicas ou exportações, os destinatários selecionados recebem os campos de viagem que aprovar para essa funcionalidade. Os serviços de rede opcionais recebem apenas as consultas de locais descritas acima. Se enviar comentários, o suporte do Mapsake recebe a sua mensagem e os anexos ou categorias de diagnóstico que ativar. O Mapsake não vende dados de utilizadores do Google nem os divulga a anunciantes ou intermediários de dados.

### Como os dados do Google são protegidos

As solicitações às APIs do Google e as solicitações de tokens usam HTTPS para encriptar os dados em trânsito. As credenciais do Google são guardadas no Porta-chaves da Apple vinculado ao dispositivo, sem sincronização com o Porta-chaves do iCloud. As solicitações do Calendário usam uma sessão de rede efémera sem cache persistente de URLs ou cookies. Os registos de viagem importados e a cache de metadados do Drive usam o armazenamento local da app. A cache de metadados está marcada para exclusão dos backups do dispositivo. A sincronização privada com o iCloud usa os controlos de acesso do CloudKit da Apple. As cópias que escolher exportar ou partilhar permanecem sob o controlo dos respetivos destinatários.

### Retenção e eliminação de dados do Google

Para as fotos do Drive selecionadas com dados de localização utilizáveis, o Mapsake também mantém um cache de metadados local contendo o ID do arquivo do Drive, a latitude, a longitude e o horário de captura disponível, a marca e o modelo da câmera e a altitude. Este cache permite que o Mapsake reconstrua locais e aplique filtros de foto sem precisar ler os arquivos selecionados novamente. Ele persiste entre os lançamentos do aplicativo sem um período de expiração automático. O cache bruto não é sincronizado com o iCloud e o Mapsake marca o arquivo de cache como excluído dos backups do dispositivo.

Sair do Google remove as credenciais salvas do Mapsake nesse dispositivo e interrompe o acesso futuro por meio dessa conexão. Isso não apaga os metadados armazenados em cache, os registros de viagem importados ou os recibos de sincronização. Você também pode revogar o acesso do Mapsake em sua conta do Google.

Para limpar o cache local de metadados de fotos, incluindo as entradas do Drive, abra Definições, Avançado, Base de dados de imagens e, em seguida, escolha Forçar reindexação. Isso limpa todo o índice de fotos e deixa seus locais marcados intactos; uma importação posterior pode reconstruir o índice. Eliminar todos os dados em Gerir dados também limpa esse cache local e remove os registros de viagem importados. Em vez disso, você pode excluir locais importados individuais. Essas ações não excluem seus arquivos originais do Google ou eventos, caches em outros dispositivos ou cópias que você exportou ou compartilhou.

Os recibos de sincronização do calendário e, em versões compatíveis de rastreamento de origem, os recibos de origem da IA são mantidos com sua configuração privada e sincronizada, sem um período de expiração automático. Os recibos do calendário retêm os identificadores de origem com hash e instantâneos de locais e datas importadas para lembrar as decisões de importação. Os recibos de origem da IA usam identificadores de registro, hashes de localização e impressões digitais para impedir que dados do Google cheguem a clientes de IA. Eles não contêm fotos originais, metadados brutos do Drive, nem títulos de eventos ou texto de localização. Esses recibos podem permanecer após o logout, a exclusão de locais ou a escolha de Eliminar todos os dados. Use os controles de exclusão de dados do aplicativo da Apple nas configurações do iCloud para remover os registros privados do iCloud restantes e limpar os dados correspondentes em seus outros dispositivos. Os backups, as exportações e as cópias dos destinatários existentes permanecem sob o controle dos respectivos proprietários.

O uso e a transferência de informações recebidas das APIs do Google pelo Mapsake seguem a Política de Dados do Usuário dos Serviços de API do Google, incluindo os requisitos de uso limitado. O Mapsake não usa dados do Google para publicidade nem para treinar modelos de IA de uso geral.

[Política de Dados do Usuário dos Serviços de API do Google](https://developers.google.com/terms/api-services-user-data-policy)

## Importação opcional do Yandex Disk.

Se você conectar o Yandex Disk, o Yandex gerencia o login e concede ao Mapsake acesso de leitura à sua conta do Disk. O Mapsake percorre apenas a pasta que você seleciona e suas subpastas. Ele lê os metadados de GPS e a data de captura das fotos e, quando o GPS está ausente, baixa temporariamente os arquivos originais selecionados para ler os dados EXIF em seu dispositivo. Os downloads são limitados e processados um de cada vez. Os arquivos originais temporários são removidos após a leitura; nenhuma foto ou token é enviado para os servidores dos desenvolvedores do Mapsake.

As credenciais são armazenadas no armazenamento seguro Keychain, vinculado ao dispositivo. Informações da conta e identificadores de recursos, coordenadas derivadas, datas e o progresso da importação podem ser armazenados localmente para retomar uma importação interrompida. As datas de captura desconhecidas permanecem desconhecidas. Você revisa os locais resultantes antes de integrá-los ao seu atlas, seguindo suas configurações privadas do iCloud e opções de compartilhamento opcionais. Esta importação adiciona locais, não fotos, ao Photo Explorer. Desconectar preserva os locais importados e as edições manuais. Você pode revogar o acesso em sua conta Yandex e reconectar quando a autorização expirar. O Yandex processa as solicitações de rede e o acesso à conta de acordo com seus próprios termos de privacidade.

## Amigos e compartilhamento público

Amigos e sincronização entre dispositivos usam o Apple CloudKit. Mapas públicos e páginas do Maplight são recursos opcionais que exibem apenas as visualizações, as estatísticas, as áreas aproximadas ou outros campos exibidos em sua tela de compartilhamento. Fotos originais nunca são incluídas. Links públicos podem ser revogados e podem ser configurados para expirar.

## Feedback dentro do aplicativo

Quando você envia feedback diretamente para a Mapsake, nosso serviço de suporte recebe a categoria, a mensagem, um endereço de contato opcional, o contexto do aplicativo e do dispositivo e apenas os anexos ou categorias de diagnóstico que são exibidos como ativados no formulário. As opções de diagnóstico podem incluir logs, dados de desempenho ou temperatura, o status do iCloud, detalhes de configuração regional, o status de seus amigos ou outros materiais necessários para reproduzir o problema. Os uploads de feedback podem ser retomados após uma interrupção. Usamos essas informações apenas para suporte, segurança, confiabilidade e melhoria do produto, as mantemos apenas pelo tempo razoavelmente necessário para esses fins e não as adicionamos a uma lista de marketing.

Você pode escolher separadamente anexar dados detalhados do Movement ao feedback. Isso envia ao desenvolvedor locais e horários exatos do período selecionado, dispositivos de origem, estimativas de transporte, precisão, correções salvas, preferências e nomes privados de lugares. A opção vem desativada, respeita as exclusões existentes e pede confirmação antes do envio. Fotos e credenciais são excluídas.

## Maplight

Maplight transforma as localizações das fotos em origens iluminadas aproximadas. Antes que o histórico do Maplight seja armazenado ou sincronizado, as coordenadas são reduzidas a uma célula de geohash de aproximadamente 1 km. Seus registros privados do iCloud contêm apenas essa célula aproximada, as categorias de origem correspondentes e a data de captura mais antiga. Eles não contêm pixels de fotos ou coordenadas de fotos brutas.

Remover uma foto de origem não remove uma descoberta do Maplight. Você pode reconstruir explicitamente o Maplight usando as fontes disponíveis ou apagar o histórico. O compartilhamento com amigos fica desativado por padrão e envia apenas totais, nunca células, datas, fontes ou uma pegada geográfica.

O Maplight público é um recurso opcional separado. Quando ativado, ele publica estatísticas e células generalizadas sem datas, fontes, origens exatas, fotos ou histórico de conquistas privadas do Maplight. A página pública rotula o resultado como generalizado por motivos de privacidade.

## Este site

Este site usa **Google Analytics** para entender as visitas às páginas, as fontes de referência e de campanha, as informações gerais do dispositivo e do navegador, a geografia aproximada e as ações, como abrir um link da App Store. O Google pode processar identificadores, cookies e informações de endereço IP de acordo com seus próprios termos. Usamos essas informações para avaliar e melhorar o site e não as combinamos com um atlas de viagens do Mapsake.

Você pode limitar os cookies no seu navegador, usar um bloqueador de conteúdo ou usar a extensão do navegador do Google para optar por não participar do Google Analytics. Os registros padrão do servidor também podem registrar brevemente solicitações, como endereço IP e carimbo de data/hora, para fins de segurança e confiabilidade.

O criador de mapas de fotos e o localizador de fotos gratuitos leem os metadados selecionados de suas imagens no seu navegador. Arquivos de fotos, nomes de arquivos, coordenadas, datas, detalhes da câmera, seleções de mapa visitado, itinerários de aeroportos e coordenadas de raio não são enviados para o Google Analytics. As seleções de mapa visitado são salvas no armazenamento local deste navegador até que você as limpe.

## Feedback do site

Apenas texto. [formulário de feedback do site](https://mapsake.app/pt/feedback) armazena a categoria, a mensagem, o endereço de contato opcional, o horário de envio e um rótulo de origem com o valor Site. Não aceita arquivos nem coleta registros de aplicativos, dados de fotos, dados Maplight ou outros diagnósticos internos. Os comentários são usados para responder a solicitações de suporte, reproduzir problemas e melhorar o Mapsake. Não são adicionados a uma lista de marketing.

O formulário utiliza **Cloudflare Turnstile** para evitar spam automatizado. Cloudflare processa as informações do navegador e da rede necessárias para avaliar o desafio de acordo com seus termos de privacidade. Mapsake verifica a resposta de curta duração e usa temporariamente um endereço IP para limitar a taxa, mas não armazena esse endereço com o registro de feedback.

## Pesquisa e tiles do mapa.

A calculadora de raio do mapa envia o texto da localização apenas para o Mapsake quando você pressiona o botão Pesquisar. O servidor encaminha esse texto para o serviço Nominatim da Fundação OpenStreetMap sem encaminhar seu endereço IP, armazena em cache os resultados da localização por até sete dias e não inclui a consulta nas análises do Mapsake. Você pode usar cliques no mapa ou coordenadas sem realizar uma pesquisa de localização.

O mapa de raio carrega estilos de mapa e tiles do OpenFreeMap. Assim como qualquer serviço de tile remoto, o provedor recebe informações ordinárias da solicitação de rede, como endereço IP, user agent e as áreas de tile solicitadas. As outras ferramentas do navegador usam dados geográficos incluídos neste site e não requerem um provedor de tile ativo.

## O que nós não fazemos.

- Sem anúncios. Sem redes de publicidade. Sem rastreamento de anúncios.
- Seus dados nunca são vendidos ou alugados.
- Não é necessário ter uma conta para usar o aplicativo principal.
- Sem análise comportamental dos seus dados de viagem dentro do aplicativo.
- Não há compartilhamento oculto com provedores de IA de terceiros.

## Seu controle.

Você pode exportar, fazer backup, restaurar e excluir permanentemente os dados da Mapsake dentro do aplicativo. Você pode revogar links públicos, desconectar amigos, desativar aprimoramentos de rede e revogar o acesso à IA remota. A exclusão do aplicativo remove seus dados locais desse dispositivo; os registros privados do iCloud e os backups permanecem sujeitos às suas configurações do iCloud e aos controles de retenção da Apple. Para solicitar a exclusão de feedback ou de outros dados mantidos pelos sistemas de suporte da Mapsake, entre em contato conosco usando o endereço abaixo.

Quando o Mapsake usa um provedor de serviços que atua em seu nome, esse provedor é limitado ao propósito divulgado e deve proteger os dados de acordo com esta política e os requisitos aplicáveis. Os serviços que você escolhe conectar de forma independente, incluindo um assistente de IA de terceiros ou um servidor auto-hospedado, também estão sujeitos aos seus próprios termos. O Mapsake nunca autoriza um serviço conectado a usar seus dados de viagem para fins de publicidade ou perfil não relacionados.

## Crianças

O aplicativo não é direcionado a crianças menores de 13 e não coleta intencionalmente informações pessoais delas.

## Alterações

Se esta política mudar, atualizaremos a data acima e postaremos a nova versão aqui. As alterações significativas serão refletidas no aplicativo, quando apropriado.

## Mapas compartilhados criados com o navegador.

O Criador de Mapas de Viagem salva rascunhos no seu navegador. Ao compartilhar, o nome do local selecionado, a localização, o status da lista, o título do mapa, o tema e a projeção são publicados como um instantâneo público. Qualquer pessoa com o link curto pode visualizá-lo ou revisá-lo para importar para o Mapsake. O navegador que cria o link mantém sua chave de publicação localmente. Desativar desativa o link e seu código QR de importação; imagens ou cópias salvas anteriormente permanecem com seus destinatários. As seleções de local, os títulos e as chaves de desativação não são enviados para a análise.

## Contato.

[página de suporte](https://mapsake.app/pt/support)
