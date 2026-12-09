[deploy@vps114384 backend]$ sudo /usr/local/apache/bin/apachectl stop
[sudo] Mot de passe de deploy :
Désolé, essayez de nouveau.
[sudo] Mot de passe de deploy :
Désolé, essayez de nouveau.
[sudo] Mot de passe de deploy :
AH00112: Warning: DocumentRoot [/usr/local/apache/docs/dummy-host.example.com] does not exist
AH00112: Warning: DocumentRoot [/usr/local/apache/docs/dummy-host2.example.com] does not exist
[deploy@vps114384 backend]$ clear
[deploy@vps114384 backend]$ # après la copie
[deploy@vps114384 backend]$ grep -n "CacheCatalogueMixin" courses/views.py   # doit afficher une ligne
95:class CacheCatalogueMixin:
597:class UniversiteViewSet(CacheCatalogueMixin, viewsets.ModelViewSet):
646:class FiliereViewSet(CacheCatalogueMixin, viewsets.ModelViewSet):
694:class PromotionViewSet(CacheCatalogueMixin, viewsets.ModelViewSet):
[deploy@vps114384 backend]$
[deploy@vps114384 backend]$ sudo /usr/local/apache/bin/apachectl stop
AH00112: Warning: DocumentRoot [/usr/local/apache/docs/dummy-host.example.com] does not exist
AH00112: Warning: DocumentRoot [/usr/local/apache/docs/dummy-host2.example.com] does not exist
httpd (no pid file) not running
[deploy@vps114384 backend]$ sudo /usr/local/apache/bin/apachectl start
AH00112: Warning: DocumentRoot [/usr/local/apache/docs/dummy-host.example.com] does not exist
AH00112: Warning: DocumentRoot [/usr/local/apache/docs/dummy-host2.example.com] does not exist
[deploy@vps114384 backend]$
[deploy@vps114384 backend]$ curl -i https://resumecours.gestionhospitaliare.site/api/courses/universites/ | grep -i x-catalog-cache
  % Total    % Received % Xferd  Average Speed   Time    Time     Time  Current
                                 Dload  Upload   Total   Spent    Left  Speed
  0     0    0     0    0     0      0      0 --:--:--  0:00:01 --:--:--     0X-Catalog-Cache: MISS
100 15765  100 15765    0     0   9654      0  0:00:01  0:00:01 --:--:--  9665
[deploy@vps114384 backend]$ curl -i https://resumecours.gestionhospitaliare.site/api/courses/universites/ | grep -i x-catalog-cache
  % Total    % Received % Xferd  Average Speed   Time    Time     Time  Current
                                 Dload  Upload   Total   Spent    Left  Speed
  0     0    0     0    0     0      0      0 --:--:-- --:--:-- --:--:--     0talog:1:refs:universites:list:/api/courses/universites/
 49 15765   49  7723    0     0   7362      0  0:00:02  0:00:01  0:00:01  7369X-Catalog-Cache: HIT
100 15765  100 15765    0     0  15028      0  0:00:01  0:00:01 --:--:-- 15028
[deploy@vps114384 backend]$ # X-Catalog-Cache: HIT
[deploy@vps114384 backend]$
[deploy@vps114384 backend]$ redis-cli -n 1 keys 'muhtasari:*'
1) "muhtasari:1:catalog:version"
2) "muhtasari:1:catalog:1:refs:universites:list:/api/courses/universites/"
[deploy@vps114384 backend]$ # muhtasari:1:catalog:version
[deploy@vps114384 backend]$ # muhtasari:1:catalog:1:refs:universites:list:/api/courses/universites/
[deploy@vps114384 backend]$